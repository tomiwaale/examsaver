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


# ── Public API ────────────────────────────────────────────────────────────────

async def generate_mcqs(
    text: str,
    count: int = 10,
    material_id: Optional[str] = None,
    difficulty: Difficulty = "basic",
    usmle_mode: bool = False,
) -> list[dict[str, Any]]:
    async def batch(slice_text: str, batch_count: int) -> list[dict[str, Any]]:
        prompt = _MCQ_PROMPT.format(
            count=batch_count,
            text=_truncate(slice_text),
            math_rules=_MATH_FORMATTING_RULES,
            generation_rules=_generation_rules(difficulty, usmle_mode=usmle_mode, kind="mcq"),
            topic_rule=_TOPIC_TAG_RULE,
        )
        raw, _tokens = await _chat(prompt, "generate_mcqs", material_id)
        return json.loads(raw)["questions"]

    return await _generate_batched(text, count, batch, lambda q: _dedupe_key(q.get("question")))


async def generate_flashcards(
    text: str,
    count: int = 20,
    material_id: Optional[str] = None,
    difficulty: Difficulty = "basic",
) -> list[dict[str, Any]]:
    async def batch(slice_text: str, batch_count: int) -> list[dict[str, Any]]:
        prompt = _FLASHCARD_PROMPT.format(
            count=batch_count,
            text=_truncate(slice_text),
            math_rules=_MATH_FORMATTING_RULES,
            generation_rules=_generation_rules(difficulty, kind="flashcard"),
            topic_rule=_TOPIC_TAG_RULE,
        )
        raw, _tokens = await _chat(prompt, "generate_flashcards", material_id)
        return _normalize_flashcards(json.loads(raw)["flashcards"])

    return await _generate_batched(text, count, batch, lambda c: _dedupe_key(c.get("front")))


async def generate_fill_blank(
    text: str,
    count: int = 10,
    material_id: Optional[str] = None,
    difficulty: Difficulty = "basic",
) -> list[dict[str, Any]]:
    async def batch(slice_text: str, batch_count: int) -> list[dict[str, Any]]:
        prompt = _FILL_BLANK_PROMPT.format(
            count=batch_count,
            text=_truncate(slice_text),
            math_rules=_MATH_FORMATTING_RULES,
            generation_rules=_generation_rules(difficulty, kind="fill_blank"),
            topic_rule=_TOPIC_TAG_RULE,
        )
        raw, _tokens = await _chat(prompt, "generate_fill_blank", material_id)
        return json.loads(raw)["questions"]

    return await _generate_batched(text, count, batch, lambda q: _dedupe_key(q.get("sentence")))


async def generate_summary(text: str, material_id: Optional[str] = None) -> str:
    prompt = _SUMMARY_PROMPT.format(text=_truncate(text, max_tokens=12000))
    raw, tokens = await _chat(prompt, "generate_summary", material_id, json_output=False)
    return raw


# ── Helpers ───────────────────────────────────────────────────────────────────

_MAX_RETRIES = 4
_BASE_BACKOFF = 2.0  # seconds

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
    prompt: str,
    action_type: str,
    material_id: Optional[str] = None,
    temperature: float = 0.4,
    json_output: bool = True,
) -> tuple[str, int]:
    config = types.GenerateContentConfig(
        temperature=temperature,
        response_mime_type="application/json" if json_output else "text/plain",
    )

    last_exc: Exception | None = None
    for attempt in range(_MAX_RETRIES + 1):
        if attempt:
            wait = _BASE_BACKOFF * (2 ** (attempt - 1))  # 2s, 4s, 8s, 16s
            logger.warning("Gemini 429 – retrying in %.0fs (attempt %d/%d)", wait, attempt, _MAX_RETRIES)
            await asyncio.sleep(wait)

        try:
            start = time.monotonic()
            response = await _client.aio.models.generate_content(
                model=settings.generation_model,
                contents=prompt,
                config=config,
            )
            duration_ms = int((time.monotonic() - start) * 1000)
            tokens = response.usage_metadata.total_token_count if response.usage_metadata else 0
            log_ai_call(
                action_type=action_type,
                model=settings.generation_model,
                tokens_used=tokens,
                duration_ms=duration_ms,
                material_id=material_id,
            )
            content = response.text or ""
            return _extract_json(content) if json_output else content, tokens

        except Exception as exc:
            is_rate_limit = "429" in str(exc) or "RESOURCE_EXHAUSTED" in str(exc)
            if not is_rate_limit or attempt == _MAX_RETRIES:
                raise
            last_exc = exc

    raise last_exc  # type: ignore[misc]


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


async def generate_mcqs_from_topic(topic: str, count: int) -> list[dict]:
    """Generate MCQs from a free-text topic (no source document)."""
    prompt = f"""You are an expert educator. Generate {count} multiple-choice questions about: {topic}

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

Make questions clear, factual, and educational. Vary difficulty slightly across questions."""

    raw, _tokens = await _chat(prompt, "challenge_topic_mcq", temperature=0.7)
    return json.loads(raw).get("questions", [])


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
