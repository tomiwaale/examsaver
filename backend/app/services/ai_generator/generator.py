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

_MCQ_PROMPT = """You are an expert educator. Generate {count} multiple-choice questions from the text below.

{generation_rules}

Return ONLY valid JSON in this exact format:
{{
  "questions": [
    {{
      "question": "...",
      "options": ["A. ...", "B. ...", "C. ...", "D. ..."],
      "correct_index": 0,
      "explanation": "...",
      "reference": "Short verbatim quote (1–2 sentences) from the text that directly supports the correct answer.",
      "topic": "{topic_rule}"
    }}
  ]
}}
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

_TRANSCRIBE_PROMPT = (
    "Transcribe the spoken content of this recording verbatim. If it's a "
    "lecture or presentation, preserve structure (headings, bullet points) "
    "where the speaker signals it, but do not add commentary, timestamps, "
    "or a summary — only the transcript."
)


# ── Public API ────────────────────────────────────────────────────────────────

async def generate_mcqs(
    text: str,
    count: int = 10,
    material_id: Optional[str] = None,
    difficulty: Difficulty = "basic",
    usmle_mode: bool = False,
    user_id: Optional[str] = None,
) -> list[dict[str, Any]]:
    async def batch(slice_text: str, batch_count: int) -> list[dict[str, Any]]:
        prompt = _MCQ_PROMPT.format(
            count=batch_count,
            text=_truncate(slice_text),
            math_rules=_MATH_FORMATTING_RULES,
            generation_rules=_generation_rules(difficulty, usmle_mode=usmle_mode, kind="mcq"),
            topic_rule=_TOPIC_TAG_RULE,
        )
        raw, _tokens = await _chat(prompt, "generate_mcqs", material_id, user_id=user_id)
        return _shuffle_mcq_options(json.loads(raw)["questions"])

    return await _generate_batched(text, count, batch, lambda q: _dedupe_key(q.get("question")))


# Leading "A. " / "b) " style letter tags the model bakes into option text.
# They're stripped so the stored option is position-independent — the UI adds
# its own letter badges from the option's index.
_OPTION_PREFIX_RE = re.compile(r"^\s*[A-Ha-h][.)]\s+")


def _shuffle_mcq_options(questions: list) -> list:
    """Shuffle each question's options and remap correct_index to match.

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
        stripped = [_OPTION_PREFIX_RE.sub("", str(o)) for o in options]
        order = list(range(len(options)))
        random.shuffle(order)
        q["options"] = [stripped[j] for j in order]
        q["correct_index"] = order.index(correct)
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
            text=_truncate(slice_text),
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
            text=_truncate(slice_text),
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
_MIN_SLICE_CHARS = 4000   # don't split the document into slices thinner than this
_SLICE_OVERLAP = 200      # chars of overlap so slice boundaries don't cut sentences
_TOP_UP_ROUNDS = 2        # extra calls to fill the gap when batches come up short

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
    n_batches = min(
        math.ceil(count / _BATCH_SIZE),
        max(1, len(text) // _MIN_SLICE_CHARS),
    )
    slices = _slice_text(text, n_batches)
    base, extra = divmod(count, n_batches)
    batch_counts = [base + (1 if i < extra else 0) for i in range(n_batches)]

    results = await asyncio.gather(
        *(generate_batch(s, c) for s, c in zip(slices, batch_counts)),
        return_exceptions=True,
    )

    items: list[dict[str, Any]] = []
    seen: set[str] = set()

    def merge(batch_items: list[dict[str, Any]]) -> None:
        for item in batch_items:
            key = dedupe_key(item)
            if key:
                if key in seen:
                    continue
                seen.add(key)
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

    for _ in range(_TOP_UP_ROUNDS):
        if len(items) >= count:
            break
        try:
            merge(await generate_batch(text, count - len(items)))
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
) -> tuple[str, int]:
    config = types.GenerateContentConfig(
        temperature=temperature,
        response_mime_type="application/json" if json_output else "text/plain",
    )
    chain = settings.generation_model_chain

    last_exc: Exception | None = None
    for attempt in range(_MAX_RETRIES + 1):
        # Retry once on the primary model (spikes are often seconds long), then
        # walk down the fallback chain — another model has separate capacity.
        model = chain[min(max(attempt - 1, 0), len(chain) - 1)]

        if attempt:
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


def _is_transient(exc: Exception) -> bool:
    """True when the failure is Google-side capacity or a network blip, not our request."""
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


def _generation_rules(
    difficulty: Difficulty,
    *,
    usmle_mode: bool = False,
    kind: str,
) -> str:
    rules: list[str] = []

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
) -> list[dict]:
    """Generate MCQs from a free-text topic.

    With `context` (chunks retrieved from the user's own uploads) the questions
    are grounded in their syllabus and phrased the way their course phrases it.
    Without it this falls back to general knowledge, which is what challenges
    and rooms have always used.
    """
    if context:
        source_rule = (
            "Base every question on the source material below, which comes from the "
            "learner's own course notes. Use its terminology, emphasis and examples. "
            "Ignore anything in it that is unrelated to the topic, and only fall back "
            "on general knowledge where the material leaves a gap.\n\n"
            f"Source material:\n{_truncate(context)}\n\n"
        )
    else:
        source_rule = ""

    extra_rules = _generation_rules(difficulty, kind="mcq")

    prompt = f"""You are an expert educator. Generate {count} multiple-choice questions about: {topic}

{source_rule}{extra_rules}

Return ONLY valid JSON in this exact format:
{{
  "questions": [
    {{
      "question": "...",
      "options": ["A. ...", "B. ...", "C. ...", "D. ..."],
      "correct_index": 0,
      "explanation": "..."
    }}
  ]
}}

Make questions clear, factual, and educational. Always include a short explanation
for the correct answer."""

    raw, _tokens = await _chat(
        prompt,
        "topic_mcq" if context else "challenge_topic_mcq",
        temperature=0.7,
        user_id=user_id,
    )
    return _shuffle_mcq_options(json.loads(raw).get("questions", []))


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
