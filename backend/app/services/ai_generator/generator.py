"""
AI generation service.
Produces MCQs, flashcards, fill-in-the-blank questions, and summaries
from document text using Gemini.
"""
from __future__ import annotations

import asyncio
import json
import logging
import math
import random
import re
import time
import uuid
from typing import Any, Awaitable, Callable, Literal, Optional

logger = logging.getLogger(__name__)

from google import genai
from google.genai import types

from app.core.config import settings
from app.services.ai_generator import quality
from app.services.ai_logger import log_ai_call

_client = genai.Client(api_key=settings.gemini_api_key)

Difficulty = Literal["basic", "easy", "medium", "hard"]


class GenerationUnavailableError(RuntimeError):
    """
    Every model in the chain was overloaded, rate-limited, or unreachable.
    Callers should surface this as a retryable 503, not a 500.
    """

    def __init__(self, message: str = "", *, retry_after: int = 30) -> None:
        super().__init__(
            message
            or "The AI service is busy right now. Please try again in a moment."
        )
        self.retry_after = retry_after


class _MalformedResponseError(RuntimeError):
    """The model returned something that isn't parseable JSON.

    Treated as transient: it's almost always an output-token truncation or a
    stray preamble, and a retry on the same or next model usually succeeds.
    """


# ── Prompts ───────────────────────────────────────────────────────────────────

_MATH_FORMATTING_RULES = """
Formatting rules for mathematical and scientific content:
- Wrap inline equations and expressions with single dollar signs: $E = mc^2$
- Wrap standalone/block equations with double dollar signs: $$\\int_0^\\infty e^{-x^2} dx = \\frac{\\sqrt{\\pi}}{2}$$
- Use LaTeX notation inside dollar signs: fractions as \\frac{a}{b}, subscripts as x_n, superscripts as x^n
- Use Unicode for chemical formulas where possible: H₂O, CO₂, CH₄, C₆H₁₂O₆
- For chemical equations use →: 2H₂ + O₂ → 2H₂O
- Use proper SI units: Ω, μ, °C, Δ, λ, π, θ, α, β, γ
- Plain text for non-mathematical content — do not over-use LaTeX"""

_TOPIC_TAG_RULE = (
    "A short 2-4 word label for the specific concept this item tests "
    "(e.g. Cell Membrane Transport, Newton's Third Law). Reuse the "
    "exact same label, word-for-word, for every item in this set that tests "
    "the same concept — this is used to group items by topic later, so "
    "consistent labeling matters more than precise wording."
)

# One definition of the MCQ JSON shape, shared by the document and topic
# prompts so the two can't drift apart again — the topic path previously
# omitted `reference` and `topic` entirely, leaving room and challenge
# questions untagged for the question bank.
#
# The example deliberately shows correct_index 2. Showing 0 taught the exact
# position bias that _shuffle_mcq_options exists to undo.
def _mcq_json_shape(*, topic_rule: str = "", reference: bool = True) -> str:
    fields = [
        '      "question": "Clear, focused question stem posing a concrete problem (passes the Cover Test).",',
        '      "options": ["A. ...", "B. ...", "C. ...", "D. ..."],',
        '      "correct_index": 2,',
        '      "explanation": "Why the correct answer is right AND why the key distractor '
        'traps are wrong. Name options by their content, never by letter.",',
    ]
    if reference:
        fields.append(
            '      "reference": "Short verbatim quote (1–2 sentences) from the text '
            'that directly supports the correct answer.",'
        )
    if topic_rule:
        fields.append(f'      "topic": "{topic_rule}",')
    body = "\n".join(fields).rstrip(",")
    return '{\n  "questions": [\n    {\n' + body + "\n    }\n  ]\n}"


_MCQ_PROMPT = """You are an expert educator and professional exam item writer. Generate {count} high-yield multiple-choice questions from the text below.

{generation_rules}

Return ONLY valid JSON in this exact format:
{json_shape}
{math_rules}
Text:
{text}"""

_FLASHCARD_PROMPT = """You are an expert educator. Generate {count} flashcards from the text below.

Follow these flashcard quality rules:
- Each card should test exactly one idea, fact, or relationship.
- Prefer short, specific prompts and short answers.
- Avoid cards that ask for long unordered lists or broad summaries.
- Rewrite vague statements into direct recall questions when possible.
- If a fact is complex, split it into multiple simpler cards instead of one dense card.

{generation_rules}

Return ONLY valid JSON:
{{
  "flashcards": [
    {{
      "front": "question or term",
      "back": "answer or definition",
      "topic": "{topic_rule}"
    }}
  ]
}}
{math_rules}
Text:
{text}"""

_FILL_BLANK_PROMPT = """You are an expert educator. Generate {count} fill-in-the-blank questions from the text below.

{generation_rules}

Return ONLY valid JSON:
{{
  "questions": [
    {{
      "sentence": "The _____ is responsible for ...",
      "answer": "mitochondria",
      "context": "optional extra context",
      "topic": "{topic_rule}"
    }}
  ]
}}
{math_rules}
Text:
{text}"""

_SUMMARY_PROMPT = """You are an expert academic summariser.
Produce a structured, concise summary of the text below.
Include: key concepts, important definitions, and main takeaways.
Format with clear headings using Markdown.

Text:
{text}"""

# Turning a transcript into notes a student would actually revise from.
#
# Deliberately NOT _SUMMARY_PROMPT. A summary compresses — it is allowed to drop
# the dosage, the exception, the thing the consultant said once. These notes
# have to keep all of that and merely organise it: the student recorded a
# lecture because they wanted what was said, not the gist of it.
#
# The "do not invent" line matters more here than anywhere else in this file.
# A model filling a gap in a half-heard sentence produces a plausible,
# confident, wrong fact — and the student will revise from it.
_NOTES_PROMPT = """You are turning a recorded lecture or teaching session into
clean study notes for a medical student.

Rewrite the transcript below as structured notes in Markdown:

- Group related points under `##` headings that name the topic being discussed.
- Use `**bold**` for a term being defined, and `-` bullets for lists, criteria,
  causes, doses and steps.
- Keep every clinical fact: drug names, doses, values, thresholds, exceptions
  and anything stated as important. Detail is the point.
- Drop only what carries no information — filler, false starts, repetition,
  crosstalk, "does that make sense", administrative chat about timetables.
- Write in clean prose and bullets. Do not keep speaker labels.
- If the speaker explicitly flags something as examinable or commonly missed,
  keep that emphasis.

Do not invent anything. If part of the transcript is garbled or a word is
clearly mis-transcribed, keep the student's ability to spot it: write what was
heard and mark it `[unclear]` rather than guessing at what was meant. Never
add facts that were not said, and never add a closing summary.

Transcript:
{text}"""

_TRANSCRIBE_PROMPT = (
    "Transcribe the spoken content of this recording verbatim. If it's a "
    "lecture or presentation, preserve structure (headings, bullet points) "
    "where the speaker signals it, but do not add commentary, timestamps, "
    "or a summary — only the transcript."
)


# Structured-output schema for MCQ batches. Belt to the prompt's braces: the
# model is constrained to emit the right shape rather than merely asked for it,
# which removes the truncated/creative-JSON failure mode. Option count and
# index range are still checked by quality.validate_mcqs — the schema's array
# bounds are advisory on some model versions, so correctness never depends on
# them being honoured.
def _mcq_response_schema(*, reference: bool = True) -> types.Schema:
    properties = {
        "question": types.Schema(type=types.Type.STRING),
        "options": types.Schema(
            type=types.Type.ARRAY,
            items=types.Schema(type=types.Type.STRING),
            min_items=4,
            max_items=4,
        ),
        "correct_index": types.Schema(type=types.Type.INTEGER),
        "explanation": types.Schema(type=types.Type.STRING),
        "topic": types.Schema(type=types.Type.STRING),
    }
    required = ["question", "options", "correct_index", "explanation", "topic"]
    if reference:
        properties["reference"] = types.Schema(type=types.Type.STRING)
        required.append("reference")

    return types.Schema(
        type=types.Type.OBJECT,
        properties={
            "questions": types.Schema(
                type=types.Type.ARRAY,
                items=types.Schema(
                    type=types.Type.OBJECT,
                    properties=properties,
                    required=required,
                    property_ordering=required,
                ),
            )
        },
        required=["questions"],
    )


# ── Public API ────────────────────────────────────────────────────────────────

async def generate_mcqs(
    text: str,
    count: int = 10,
    material_id: Optional[str] = None,
    difficulty: Difficulty = "basic",
    usmle_mode: bool = False,
    user_id: Optional[str] = None,
    verify: bool = False,
) -> list[dict[str, Any]]:
    """Generate MCQs grounded in `text`.

    `verify` adds an LLM critic pass over each batch that drops questions with
    weak distractors or no exam value. It costs an extra call per batch, so it's
    gated to paid plans by the routes.
    """
    async def batch(slice_text: str, batch_count: int) -> list[dict[str, Any]]:
        source = _truncate(slice_text, max_tokens=_SLICE_TOKEN_BUDGET)
        prompt = _MCQ_PROMPT.format(
            count=batch_count,
            text=source,
            math_rules=_MATH_FORMATTING_RULES,
            generation_rules=_generation_rules(difficulty, usmle_mode=usmle_mode, kind="mcq"),
            json_shape=_mcq_json_shape(topic_rule=_TOPIC_TAG_RULE),
        )
        raw, _tokens = await _chat(
            prompt,
            "generate_mcqs",
            material_id,
            user_id=user_id,
            model_chain=settings.mcq_model_chain,
            max_output_tokens=_GENERATION_MAX_OUTPUT_TOKENS,
            response_schema=_mcq_response_schema(),
        )
        questions = _shuffle_mcq_options(json.loads(raw).get("questions") or [])
        return await _enforce_mcq_quality(
            questions,
            source,
            verify=verify,
            user_id=user_id,
            material_id=material_id,
        )

    return await _generate_batched(text, count, batch, lambda q: _dedupe_key(q.get("question")))


async def _enforce_mcq_quality(
    questions: list[dict[str, Any]],
    source: Optional[str],
    *,
    verify: bool,
    user_id: Optional[str],
    material_id: Optional[str],
) -> list[dict[str, Any]]:
    """Run the deterministic checks, then the critic when the plan allows it.

    Deterministic first so the critic never spends tokens judging items that are
    already mechanically broken.
    """
    generated = len(questions)
    kept, rejected = quality.validate_mcqs(questions, source_text=source)

    if verify and kept:
        kept, review_rejected = await quality.review_mcqs(
            kept,
            source or "(no source text — judge on general correctness)",
            chat=_chat,
            model_chain=settings.mcq_model_chain,
            user_id=user_id,
            material_id=material_id,
        )
        rejected += review_rejected

    if rejected:
        logger.info(
            "mcq quality: kept %d/%d (%s)",
            len(kept), generated, dict(rejected),
        )
    return kept


# Leading "A. " / "b) " style letter tags the model bakes into option text.
# They're stripped so the stored option is position-independent — the UI adds
# its own letter badges from the option's index.
_OPTION_PREFIX_RE = re.compile(r"^\s*[A-Ha-h][.)]\s+")


# Explanations name options by letter all the time — "The correct answer is D.",
# "Options A, B and C are other categories" — however firmly the prompt asks them
# not to. Those letters describe the order the model emitted, so shuffling the
# options below turns every one of them into a contradiction: the UI ticks option
# A while the explanation underneath insists the answer is D. The question bank
# re-shuffles on every draw, so a banked question breaks afresh each time it is
# served. The letters are therefore rewritten along with the options.
#
# Only letters in an option-referring context are touched — a bare "B" elsewhere
# is far more likely to be vitamin B or a blood group than an option.
_LETTER = r"\(?[A-H]\)?"
_LETTER_JOIN = r"(?:\s*,\s*(?:and\s+|or\s+)?|\s+(?:and|or)\s+|\s*[&/]\s*)"
_LETTER_LIST = rf"{_LETTER}(?:{_LETTER_JOIN}{_LETTER})*"

# The lead phrase is captured separately from the letters so only the letters are
# ever rewritten: "Choice C" and "Alternatives A and B" lead with a letter that
# is itself in A–H, and a blind substitution over the whole match mangles them.
_LETTER_REF_RE = re.compile(
    # "option B", "options A, B and C", "the correct choice is D"
    rf"(?P<lead>\b(?:[Oo]ptions?|[Cc]hoices?|[Aa]lternatives?)\s+(?:is\s+|are\s+)?)"
    rf"(?P<letters>{_LETTER_LIST})(?![A-Za-z])"
    # "the answer is D." — a trailing letter only, so "the answer is A protein"
    # (a real sentence) is left alone.
    rf"|(?P<lead2>\b[Aa]nswers?\s+(?:is|are|was|were)\s*:?\s*)"
    rf"(?P<letters2>{_LETTER_LIST})(?=\s*(?:[.,;:!?)\]]|$))"
)

# The claim an explanation makes about which option is right, so a stale claim
# can be spotted: "the correct answer is D", "option D is correct".
_ANSWER_CLAIM_RE = re.compile(
    rf"\b[Aa]nswers?\s+(?:is|was)\s*:?\s*\(?(?P<letter>[A-H])\)?(?=\s*(?:[.,;:!?)\]]|$))"
    rf"|\b(?:[Oo]ption|[Cc]hoice)\s+\(?(?P<letter2>[A-H])\)?\s+(?:is|was)\s+"
    rf"(?:the\s+)?(?:correct|right)\b"
)


def _relabel_letter_refs(text: str, letters: dict[str, str]) -> str:
    """Rewrite option letters inside option-referring phrases only."""
    def swap(match: re.Match) -> str:
        lead = match.group("lead") or match.group("lead2")
        found = match.group("letters")
        if found is None:
            found = match.group("letters2")
        return lead + re.sub(
            r"[A-H]", lambda m: letters.get(m.group(0), m.group(0)), found
        )

    return _LETTER_REF_RE.sub(swap, text)


def _answer_claim_letter(text: str) -> Optional[str]:
    """The option letter an explanation claims is correct, if it names one."""
    match = _ANSWER_CLAIM_RE.search(text)
    if not match:
        return None
    return match.group("letter") or match.group("letter2")


def _repair_stale_answer_claim(text: str, correct: int) -> str:
    """Realign an explanation that names the wrong option letter.

    Rows banked before explanations were shuffled alongside their options carry
    letters that no longer match what they were written about, and a model
    occasionally miscounts its own list. Transposing the claimed letter with the
    real one fixes the headline claim and keeps collective statements about the
    distractors ("options A, B and C are...") naming exactly the other three.
    """
    claimed = _answer_claim_letter(text)
    actual = chr(65 + correct)
    if claimed is None or claimed == actual:
        return text
    return _relabel_letter_refs(text, {claimed: actual, actual: claimed})


def _shuffle_mcq_options(questions: list) -> list:
    """Shuffle each question's options, remapping the answer and its explanation.

    The model overwhelmingly parks the correct answer at index 0 (the prompt's
    JSON example shows `"correct_index": 0`, and LLMs list the right answer
    first anyway), so without this pass most answers are option A — memorise
    "always pick A" and you ace any quiz. Runs at the parse choke points, so
    saved quizzes, the shared question bank, room fallbacks, and topic
    challenges all get unbiased answer positions.
    """
    for q in questions:
        options = q.get("options")
        correct = q.get("correct_index")
        if (
            not isinstance(options, list)
            or len(options) < 2
            or not isinstance(correct, int)
            or not 0 <= correct < len(options)
        ):
            continue
        explanation = q.get("explanation")
        if isinstance(explanation, str) and explanation:
            # Realign before shuffling, so the remap below carries a claim that
            # was already true rather than propagating a stale one.
            q["explanation"] = explanation = _repair_stale_answer_claim(
                explanation, correct
            )

        stripped = [_OPTION_PREFIX_RE.sub("", str(o)) for o in options]
        order = list(range(len(options)))
        random.shuffle(order)
        q["options"] = [stripped[j] for j in order]
        q["correct_index"] = order.index(correct)

        if isinstance(explanation, str) and explanation:
            letters = {
                chr(65 + old): chr(65 + new) for new, old in enumerate(order)
            }
            q["explanation"] = _relabel_letter_refs(explanation, letters)
    return questions


async def generate_flashcards(
    text: str,
    count: int = 20,
    material_id: Optional[str] = None,
    difficulty: Difficulty = "basic",
    user_id: Optional[str] = None,
) -> list[dict[str, Any]]:
    async def batch(slice_text: str, batch_count: int) -> list[dict[str, Any]]:
        prompt = _FLASHCARD_PROMPT.format(
            count=batch_count,
            text=_truncate(slice_text, max_tokens=_SLICE_TOKEN_BUDGET),
            math_rules=_MATH_FORMATTING_RULES,
            generation_rules=_generation_rules(difficulty, kind="flashcard"),
            topic_rule=_TOPIC_TAG_RULE,
        )
        raw, _tokens = await _chat(prompt, "generate_flashcards", material_id, user_id=user_id)
        return _normalize_flashcards(json.loads(raw)["flashcards"])

    return await _generate_batched(text, count, batch, lambda c: _dedupe_key(c.get("front")))


async def generate_fill_blank(
    text: str,
    count: int = 10,
    material_id: Optional[str] = None,
    difficulty: Difficulty = "basic",
    user_id: Optional[str] = None,
) -> list[dict[str, Any]]:
    async def batch(slice_text: str, batch_count: int) -> list[dict[str, Any]]:
        prompt = _FILL_BLANK_PROMPT.format(
            count=batch_count,
            text=_truncate(slice_text, max_tokens=_SLICE_TOKEN_BUDGET),
            math_rules=_MATH_FORMATTING_RULES,
            generation_rules=_generation_rules(difficulty, kind="fill_blank"),
            topic_rule=_TOPIC_TAG_RULE,
        )
        raw, _tokens = await _chat(prompt, "generate_fill_blank", material_id, user_id=user_id)
        return json.loads(raw)["questions"]

    return await _generate_batched(text, count, batch, lambda q: _dedupe_key(q.get("sentence")))


async def generate_summary(
    text: str,
    material_id: Optional[str] = None,
    user_id: Optional[str] = None,
) -> str:
    prompt = _SUMMARY_PROMPT.format(text=_truncate(text, max_tokens=12000))
    raw, tokens = await _chat(
        prompt, "generate_summary", material_id, json_output=False, user_id=user_id
    )
    return raw


async def format_notes(
    transcript: str,
    user_id: Optional[str] = None,
) -> str:
    """Organise a raw transcript into study notes, without losing what was said.

    Separate from generate_summary because the jobs are opposite: a summary is
    allowed to compress a lecture down to its gist, and these notes must not.
    The transcript stays on record either way, so a bad rewrite is recoverable
    — which is why this is generated after the note is already `ready` rather
    than gating it.
    """
    prompt = _NOTES_PROMPT.format(text=_truncate(transcript, max_tokens=24000))
    raw, _tokens = await _chat(
        prompt, "format_notes", json_output=False, user_id=user_id
    )
    return raw


async def transcribe_youtube(url: str, user_id: Optional[str] = None) -> str:
    """Ask Gemini to transcribe a public YouTube video's spoken content.

    Gemini accepts a YouTube URL directly as a content part for supported
    models — no download or separate transcript-fetching library needed.
    Fails for private/age-restricted/unavailable videos; callers should
    translate that into a friendly message rather than surfacing it raw.
    """
    parts = [
        types.Part(file_data=types.FileData(file_uri=url)),
        types.Part(text=_TRANSCRIBE_PROMPT),
    ]
    text, _tokens = await _chat(parts, "transcribe_youtube", json_output=False, user_id=user_id)
    return text


async def transcribe_media_file(
    file_path: str,
    mime_type: Optional[str] = None,
    user_id: Optional[str] = None,
) -> str:
    """Upload a local audio/video file to Gemini and ask for a verbatim transcript."""

    def _upload_and_wait():
        config = types.UploadFileConfig(mime_type=mime_type) if mime_type else None
        uploaded = _client.files.upload(file=file_path, config=config)
        while uploaded.state.name == "PROCESSING":
            time.sleep(2)
            uploaded = _client.files.get(name=uploaded.name)
        if uploaded.state.name == "FAILED":
            raise GenerationUnavailableError("Gemini could not process this media file.")
        return uploaded

    # The upload+poll loop is blocking and can take a while for longer
    # recordings — run it off the event loop so it doesn't stall the rest of
    # the backend's concurrent requests.
    uploaded_file = await asyncio.to_thread(_upload_and_wait)
    parts = [uploaded_file, types.Part(text=_TRANSCRIBE_PROMPT)]
    text, _tokens = await _chat(parts, "transcribe_media", json_output=False, user_id=user_id)
    return text


# ── Helpers ───────────────────────────────────────────────────────────────────

_MAX_RETRIES = 4
_BASE_BACKOFF = 1.0   # seconds
_MAX_BACKOFF = 8.0    # cap per-attempt wait so a request never stalls for a minute
_MAX_RATE_LIMIT_BACKOFF = 20.0  # only once the whole model chain is rate-limited

_TRANSIENT_STATUS_CODES = {408, 429, 500, 502, 503, 504}

# Fallback matching for errors that carry no status code (transport failures,
# wrapped exceptions): capacity pressure on Google's side, or a network blip.
_TRANSIENT_MARKERS = (
    "429", "resource_exhausted", "rate limit", "quota",
    "500", "internal error",
    "502", "bad gateway",
    "503", "unavailable", "overloaded", "high demand",
    "504", "deadline_exceeded", "timeout", "timed out",
    "connection reset", "connection error", "connection aborted",
    "temporarily unavailable",
)

_BATCH_SIZE = 25          # items per LLM call — larger single asks under-deliver
_SLICE_OVERLAP = 200      # chars of overlap so slice boundaries don't cut sentences
_TOP_UP_ROUNDS = 2        # extra calls to fill the gap when batches come up short
_TARGET_SLICE_CHARS = 16000   # aim for slices around this size when partitioning
_MAX_BATCHES = 10         # ceiling on parallel calls per generation

# Per-slice input ceiling. Gemini Flash takes a 1M-token context, so the old
# 8k-token cap was throwing away most of every long document — and throwing it
# away as the tail of each slice, an invisible comb rather than an honest
# prefix. 24k tokens x 10 batches covers ~960k chars in full.
_SLICE_TOKEN_BUDGET = 24000

# Room for a full batch of MCQs plus the thinking tokens the 2.5 line spends
# before emitting them; without a ceiling a long response silently truncates
# and the batch is lost to a parse error.
_GENERATION_MAX_OUTPUT_TOKENS = 16384

_BatchFn = Callable[[str, int], Awaitable[list[dict[str, Any]]]]


async def _generate_batched(
    text: str,
    count: int,
    generate_batch: _BatchFn,
    dedupe_key: Callable[[dict[str, Any]], str],
) -> list[dict[str, Any]]:
    """
    Split large requests into parallel batches, each grounded in a different
    slice of the document, then merge, de-duplicate, and top-up if short.
    """
    # Ensure full-document coverage:
    # If a document is long, partition across the text so questions sample
    # from beginning to end, rather than truncating at the first slice.
    doc_slices = max(1, math.ceil(len(text) / _TARGET_SLICE_CHARS))
    count_slices = max(1, math.ceil(count / _BATCH_SIZE))
    # Never more slices than questions — a batch asked for zero items is wasted.
    # Beyond that, coverage wins: one question drawn from each of six slices
    # beats six drawn from the opening chapter.
    n_batches = min(max(doc_slices, count_slices), _MAX_BATCHES, max(1, count))
    slices = _slice_text(text, n_batches)
    base, extra = divmod(count, n_batches)
    batch_counts = [base + (1 if i < extra else 0) for i in range(n_batches)]

    results = await asyncio.gather(
        *(generate_batch(s, c) for s, c in zip(slices, batch_counts)),
        return_exceptions=True,
    )

    items: list[dict[str, Any]] = []
    seen: set[str] = set()
    seen_keys: list[frozenset[str]] = []

    def merge(batch_items: list[dict[str, Any]]) -> None:
        for item in batch_items:
            key = dedupe_key(item)
            if key:
                if key in seen:
                    continue
                # Overlapping slices and top-up rounds re-cover the same
                # material, so the same fact comes back reworded far more often
                # than it comes back byte-identical.
                near_key = quality.near_duplicate_key(key)
                if quality.is_near_duplicate(near_key, seen_keys):
                    continue
                seen.add(key)
                seen_keys.append(near_key)
            items.append(item)

    first_error: BaseException | None = None
    for result in results:
        if isinstance(result, BaseException):
            first_error = first_error or result
            logger.warning("Generation batch failed: %s", result)
            continue
        merge(result)

    if not items and first_error:
        raise first_error

    for round_index in range(_TOP_UP_ROUNDS):
        if len(items) >= count:
            break
        try:
            # Rotate through the slices rather than re-reading the whole
            # document: a top-up on the full text re-mines the opening chunk
            # the first batch already exhausted, which is the likeliest source
            # of duplicates.
            slice_text = slices[round_index % len(slices)]
            merge(await generate_batch(slice_text, count - len(items)))
        except Exception as exc:
            logger.warning("Top-up generation failed: %s", exc)
            break

    return items[:count]


def _slice_text(text: str, n_slices: int) -> list[str]:
    """Split text into contiguous, slightly overlapping slices."""
    if n_slices <= 1:
        return [text]
    slice_len = math.ceil(len(text) / n_slices)
    slices = []
    for i in range(n_slices):
        start = max(i * slice_len - _SLICE_OVERLAP, 0)
        end = min((i + 1) * slice_len + _SLICE_OVERLAP, len(text))
        slices.append(text[start:end])
    return slices


def _dedupe_key(value: Any) -> str:
    return re.sub(r"[^a-z0-9]+", " ", str(value or "").lower()).strip()


async def _chat(
    prompt: Any,  # str for text prompts, or a list of content parts (transcription calls)
    action_type: str,
    material_id: Optional[str] = None,
    temperature: float = 0.4,
    json_output: bool = True,
    user_id: Optional[str] = None,
    model_chain: Optional[list[str]] = None,
    response_schema: Any = None,
    max_output_tokens: Optional[int] = None,
) -> tuple[str, int]:
    config = types.GenerateContentConfig(
        temperature=temperature,
        response_mime_type="application/json" if json_output else "text/plain",
        **({"response_schema": response_schema} if response_schema else {}),
        **({"max_output_tokens": max_output_tokens} if max_output_tokens else {}),
    )
    chain = model_chain or settings.generation_model_chain

    last_exc: Exception | None = None
    model_index = 0
    repeated_current = False      # already had a second go at this model?
    wait_override: Optional[float] = None

    for attempt in range(_MAX_RETRIES + 1):
        model = chain[min(model_index, len(chain) - 1)]

        if attempt:
            if wait_override is not None:
                wait = min(wait_override, _MAX_RATE_LIMIT_BACKOFF)
            else:
                wait = min(_BASE_BACKOFF * (2 ** (attempt - 1)), _MAX_BACKOFF)
            wait += random.uniform(0, wait / 2)  # jitter so parallel batches don't sync up
            logger.warning(
                "Gemini call failed (%s) – retrying on %s in %.1fs (attempt %d/%d)",
                last_exc, model, wait, attempt, _MAX_RETRIES,
            )
            await asyncio.sleep(wait)

        try:
            start = time.monotonic()
            response = await _client.aio.models.generate_content(
                model=model,
                contents=prompt,
                config=config,
            )
            duration_ms = int((time.monotonic() - start) * 1000)
            tokens = response.usage_metadata.total_token_count if response.usage_metadata else 0
            content = response.text or ""
            payload = _extract_json(content) if json_output else content

            # Parse here rather than in the caller so a truncated or malformed
            # response is retried like any other transient failure. Left to the
            # caller it surfaced as a JSONDecodeError that _is_transient never
            # saw, throwing away the whole batch — and 500ing the request when
            # that batch was the only one.
            if json_output:
                try:
                    json.loads(payload)
                except (json.JSONDecodeError, TypeError) as exc:
                    raise _MalformedResponseError(
                        f"{model} returned unparseable JSON ({len(content)} chars)"
                    ) from exc

            # Logging is a blocking HTTP insert — hand it to a thread and don't
            # await it, so analytics never adds latency to a user's generation.
            _spawn_log(asyncio.to_thread(
                log_ai_call,
                action_type=action_type,
                model=model,
                tokens_used=tokens,
                duration_ms=duration_ms,
                user_id=user_id,
                material_id=material_id,
                items_generated=_count_items(payload, json_output),
            ))
            return payload, tokens

        except Exception as exc:
            if not _is_transient(exc):
                raise
            last_exc = exc
            wait_override = None

            if _is_rate_limit(exc):
                # Per-model quota. Another second on this model changes nothing,
                # so spend the attempt on the next model instead of burning it.
                model_index += 1
                repeated_current = False
                if model_index >= len(chain):
                    # Chain exhausted — waiting is all that is left, so wait as
                    # long as Google actually asked rather than our own guess.
                    wait_override = _retry_delay_seconds(exc)
            elif not repeated_current:
                # Capacity spike or a blip: give the same model one more go.
                repeated_current = True
            else:
                model_index += 1
                repeated_current = False

    raise GenerationUnavailableError() from last_exc


# asyncio only holds a weak reference to a task, so a fire-and-forget task can
# be garbage-collected mid-flight. Keep a strong ref until it finishes.
_log_tasks: set[asyncio.Task] = set()


def _spawn_log(coro) -> None:
    task = asyncio.create_task(coro)
    _log_tasks.add(task)
    task.add_done_callback(_log_tasks.discard)


def _count_items(payload: str, json_output: bool) -> int:
    """
    How many items this response produced, for the admin generation stats.

    The response shape varies by content type ("questions", "flashcards", …),
    so rather than hard-coding keys we count the first list in the object.
    A summary is one item. Counting must never break generation, so any
    malformed payload just reports 0.
    """
    if not json_output:
        return 1
    try:
        data = json.loads(payload)
    except (ValueError, TypeError):
        return 0
    if isinstance(data, list):
        return len(data)
    if isinstance(data, dict):
        for value in data.values():
            if isinstance(value, list):
                return len(value)
    return 0


def _is_rate_limit(exc: Exception) -> bool:
    """True for a 429 — quota, not capacity.

    Worth telling apart from a 503: a capacity spike clears in seconds, so
    repeating the same model is reasonable. A quota does not clear on that
    scale, and it is metered per project *per model*, so the only thing that
    helps is moving to the next model in the chain.
    """
    code = getattr(exc, "code", None)
    if isinstance(code, int):
        return code == 429

    message = str(exc).lower()
    return "429" in message or "resource_exhausted" in message


def _retry_delay_seconds(exc: Exception) -> Optional[float]:
    """Google's own `retryDelay` from a 429, when it sends one."""
    match = re.search(r"retrydelay['\"]?\s*:\s*['\"]?(\d+(?:\.\d+)?)s", str(exc), re.I)
    if not match:
        match = re.search(r"please retry in (\d+(?:\.\d+)?)s", str(exc), re.I)
    if not match:
        return None
    try:
        return float(match.group(1))
    except ValueError:
        return None


def _is_transient(exc: Exception) -> bool:
    """True when the failure is Google-side capacity or a network blip, not our request."""
    if isinstance(exc, _MalformedResponseError):
        return True

    # google-genai carries the HTTP status on APIError — trust it over the text.
    code = getattr(exc, "code", None)
    if isinstance(code, int):
        return code in _TRANSIENT_STATUS_CODES

    message = str(exc).lower()
    return any(marker in message for marker in _TRANSIENT_MARKERS)


def _truncate(text: str, max_tokens: int = 8000) -> str:
    """Very rough token estimate: 1 token ≈ 4 chars."""
    limit = max_tokens * 4
    return text[:limit] if len(text) > limit else text


def _normalize_flashcards(cards: list[dict[str, Any]]) -> list[dict[str, Any]]:
    normalized: list[dict[str, Any]] = []
    for card in cards:
        front = str(card.get("front") or "").strip()
        back = str(card.get("back") or "").strip()
        if not front or not back:
            continue
        topic = str(card.get("topic") or "").strip()
        normalized.append(
            {
                "id": str(card.get("id") or uuid.uuid4()),
                "front": front,
                "back": back,
                **({"topic": topic} if topic else {}),
            }
        )
    return normalized


# How much of an MCQ set is single-best-answer style — near-miss options a
# student only gets past by reading the stem closely. Deliberately never "all":
# a set made entirely of near-misses tests stamina and close reading more than
# knowledge, and easy mode exists for students still learning the basics.
_BEST_ANSWER_SHARE: dict[str, str] = {
    "basic": "about a third",
    "easy": "no more than one in five",
    "medium": "about half",
    "hard": "about three in four",
}


def _generation_rules(
    difficulty: Difficulty,
    *,
    usmle_mode: bool = False,
    kind: str,
) -> str:
    rules: list[str] = []

    if kind == "mcq":
        rules.extend([
            "High-Yield Focus: Test essential concepts, principles, mechanisms, and core definitions. Do NOT test document administrative trivia, slide numbers, dates, author names, course codes, table of contents, or syllabus logistics.",
            "The Cover Test: The question stem must pose a focused, unambiguous problem so a prepared student can formulate the answer before reading the options. NEVER use lazy stems such as 'Which of the following is true/false?' or 'According to the text...'.",
            "Plausible Distractors: Every incorrect option must be a realistic, plausible alternative (e.g. related mechanisms, common student misconceptions, or closely related terms). Never use absurd, obviously false, or placeholder options.",
            f"Single Best Answer: Write {_BEST_ANSWER_SHARE[difficulty]} of the questions in single-best-answer style. In these, two or three of the wrong options are near-misses: statements that are true or partly true, but not the best answer to exactly what the stem asks. Build near-misses from the distinctions examiners test — first-line versus also effective; most common versus a recognised cause; initial step versus definitive management; the drug class's mechanism versus this drug's; the right process in the wrong direction, site or timing; an answer that would be right but for one detail in the stem. Phrase these stems to ask for the most likely, best, most appropriate, or first option.",
            "Decided by the Stem: The detail that separates the best answer from the near-misses (a qualifier, a finding, a timing, a patient detail) must be stated in the stem. A student who reads carefully and knows the material must arrive at exactly one answer, and an expert must agree with the key without debate. If two options are equally defensible, rewrite the question.",
            "Fair Difficulty: Make questions hard through the content, never through the wording. No double negatives, no NOT/EXCEPT stems, no options that differ only by a trivial word, and no deliberately misleading grammar.",
            "Option Symmetry: Keep all 4 answer options balanced in length, grammatical structure, and complexity so the correct answer never gives itself away.",
            "Prohibited Choices: Strictly NEVER use 'All of the above', 'None of the above', 'Both A and B', or similar options.",
            "Diagnostic Explanations: Explain why the correct answer is right AND briefly clarify why key distractor traps are incorrect. For a near-miss, say what is true about it and which detail in the stem makes it not the best answer.",
            "Letter-Free Explanations: NEVER identify an option by letter or position in the explanation ('the correct answer is B', 'options A and C'). The options are re-ordered before the student sees them, so letters are meaningless. Refer to an option by its content instead.",
            "Answer Placement: Vary which option is correct across the set — do not park the answer at the same index each time.",
        ])
    elif kind == "fill_blank":
        rules.extend([
            "The blank MUST replace a high-yield keyword, mechanism, or core concept (never articles, prepositions, or trivial adjectives).",
            "Ensure the sentence provides sufficient context so that only one unambiguous word or short phrase correctly fits.",
        ])
    elif kind == "flashcard":
        rules.extend([
            "Test essential principles, definitions, or mechanisms with direct, unambiguous prompt-and-answer pairs.",
        ])

    difficulty_rule = _difficulty_rule(difficulty, kind)
    if difficulty_rule:
        rules.append(difficulty_rule)

    if kind == "mcq" and usmle_mode:
        rules.append(
            "Use a clinical vignette style when the source supports it. Test diagnosis, "
            "mechanism, management, or next-best-step reasoning, but keep every answer "
            "grounded in the provided text."
        )

    if not rules:
        return ""

    return "Generation requirements:\n- " + "\n- ".join(rules)


def _extract_json(raw: str) -> str:
    """Strip markdown code fences that Gemini occasionally wraps around JSON."""
    raw = raw.strip()
    match = re.search(r"```(?:json)?\s*([\s\S]+?)\s*```", raw)
    return match.group(1) if match else raw


async def generate_mcqs_from_topic(
    topic: str,
    count: int,
    user_id: Optional[str] = None,
    *,
    context: Optional[str] = None,
    difficulty: Difficulty = "basic",
    verify: bool = False,
) -> list[dict]:
    """Generate MCQs from a free-text topic.

    With `context` (chunks retrieved from the user's own uploads) the questions
    are grounded in their syllabus and phrased the way their course phrases it.
    Without it this falls back to general knowledge, which is what challenges
    and rooms have always used.
    """
    source = _truncate(context, max_tokens=_SLICE_TOKEN_BUDGET) if context else None
    if source:
        source_rule = (
            "Base every question on the source material below, which comes from the "
            "learner's own course notes. Use its terminology, emphasis and examples. "
            "Ignore anything in it that is unrelated to the topic, and only fall back "
            "on general knowledge where the material leaves a gap.\n\n"
            f"Source material:\n{source}\n\n"
        )
    else:
        source_rule = ""

    extra_rules = _generation_rules(difficulty, kind="mcq")
    # `reference` only when there's something to quote — ungrounded topic
    # questions have no source, and asking for a quote invites an invented one.
    json_shape = _mcq_json_shape(topic_rule=_TOPIC_TAG_RULE, reference=bool(source))

    prompt = f"""You are an expert educator and professional exam item writer. Generate {count} high-yield multiple-choice questions about: {topic}

{source_rule}{extra_rules}

Return ONLY valid JSON in this exact format:
{json_shape}
{_MATH_FORMATTING_RULES}

Make questions clear, rigorous, and educational with plausible, balanced distractors. Always include a diagnostic explanation covering both the right answer and common pitfalls."""

    raw, _tokens = await _chat(
        prompt,
        "topic_mcq" if context else "challenge_topic_mcq",
        temperature=0.4,
        user_id=user_id,
        model_chain=settings.mcq_model_chain,
        max_output_tokens=_GENERATION_MAX_OUTPUT_TOKENS,
        response_schema=_mcq_response_schema(reference=bool(source)),
    )
    questions = _shuffle_mcq_options(json.loads(raw).get("questions", []))
    return await _enforce_mcq_quality(
        questions,
        source,
        verify=verify,
        user_id=user_id,
        material_id=None,
    )


async def explain_concept(
    concept: str,
    user_id: Optional[str] = None,
    *,
    context: Optional[str] = None,
) -> str:
    """Explain a concept — or a whole question — as markdown.

    Grounded in the user's own notes when `context` is supplied.
    """
    if context:
        source_rule = (
            "Explain it the way the learner's own course notes present it. Lead with "
            "their terminology and examples, and only add outside detail where the "
            "notes are silent — never contradict them.\n\n"
            f"Their notes:\n{_truncate(context)}\n\n"
        )
    else:
        source_rule = ""

    prompt = f"""You are an expert tutor helping a student who is revising for an exam.

Explain the following. It may be a bare term, or it may be a whole exam
question the student just got wrong — in that case explain the underlying
concept the question is testing and why the right answer is right, rather
than only naming the answer.

{concept}

{source_rule}Write in markdown, aiming for roughly 250-400 words:
- Open with a two-sentence plain-English definition, no preamble.
- Use `##` headings to break out how it works, why it matters, and a worked
  example or concrete illustration.
- Bold the terms worth memorising.
- Close with a `## Common mistakes` section naming two or three things students
  routinely get wrong about it.

Do not repeat the question back, and do not add a closing pleasantry."""

    raw, _tokens = await _chat(
        prompt,
        "concept_explainer",
        temperature=0.4,
        json_output=False,
        user_id=user_id,
    )
    return raw.strip()


def _difficulty_rule(difficulty: Difficulty, kind: str) -> str:
    if difficulty == "basic":
        return ""

    difficulty_labels = {
        "easy": "Keep items straightforward and focused on direct recall or single-step understanding.",
        "medium": "Blend recall with applied understanding so learners must connect related ideas.",
        "hard": "Emphasize nuanced distinctions, multi-step reasoning, and common misconceptions.",
    }
    rule = difficulty_labels[difficulty]

    if kind == "flashcard":
        return (
            f"Difficulty target: {difficulty}. {rule} Keep each card concise and ensure the answer "
            "fits the requested difficulty."
        )

    if kind == "fill_blank":
        return (
            f"Difficulty target: {difficulty}. {rule} Choose blanks that match the requested "
            "difficulty rather than hiding arbitrary words."
        )

    return f"Difficulty target: {difficulty}. {rule}"
