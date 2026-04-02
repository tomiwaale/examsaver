"""
AI generation service.
Produces MCQs, flashcards, fill-in-the-blank questions, and summaries
from document text using GPT-4o.
"""
from __future__ import annotations

import json
import logging
import re
import time
import uuid
from typing import Any, Literal, Optional

logger = logging.getLogger(__name__)

from openai import AsyncOpenAI

from app.core.config import settings
from app.services.ai_logger import log_ai_call

_client = AsyncOpenAI(api_key=settings.openai_api_key)

_gemini_client = AsyncOpenAI(
    api_key=settings.gemini_api_key or "placeholder",
    base_url="https://generativelanguage.googleapis.com/v1beta/openai/",
) if settings.gemini_api_key else None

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

_MCQ_PROMPT = """You are an expert educator. Generate {count} multiple-choice questions from the text below.

{generation_rules}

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
      "back": "answer or definition"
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
      "context": "optional extra context"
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
    prompt = _MCQ_PROMPT.format(
        count=count,
        text=_truncate(text),
        math_rules=_MATH_FORMATTING_RULES,
        generation_rules=_generation_rules(difficulty, usmle_mode=usmle_mode, kind="mcq"),
    )
    raw, tokens = await _chat(prompt, "generate_mcqs", material_id)
    return json.loads(raw)["questions"]


async def generate_flashcards(
    text: str,
    count: int = 20,
    material_id: Optional[str] = None,
    difficulty: Difficulty = "basic",
) -> list[dict[str, Any]]:
    prompt = _FLASHCARD_PROMPT.format(
        count=count,
        text=_truncate(text),
        math_rules=_MATH_FORMATTING_RULES,
        generation_rules=_generation_rules(difficulty, kind="flashcard"),
    )
    raw, tokens = await _chat(prompt, "generate_flashcards", material_id)
    return _normalize_flashcards(json.loads(raw)["flashcards"])


async def generate_fill_blank(
    text: str,
    count: int = 10,
    material_id: Optional[str] = None,
    difficulty: Difficulty = "basic",
) -> list[dict[str, Any]]:
    prompt = _FILL_BLANK_PROMPT.format(
        count=count,
        text=_truncate(text),
        math_rules=_MATH_FORMATTING_RULES,
        generation_rules=_generation_rules(difficulty, kind="fill_blank"),
    )
    raw, tokens = await _chat(prompt, "generate_fill_blank", material_id)
    return json.loads(raw)["questions"]


async def generate_summary(text: str, material_id: Optional[str] = None) -> str:
    prompt = _SUMMARY_PROMPT.format(text=_truncate(text, max_tokens=12000))
    raw, tokens = await _chat(prompt, "generate_summary", material_id)
    return raw


# ── Helpers ───────────────────────────────────────────────────────────────────

async def _chat(prompt: str, action_type: str, material_id: Optional[str] = None) -> tuple[str, int]:
    start = time.monotonic()
    response = await _client.chat.completions.create(
        model=settings.generation_model,
        messages=[{"role": "user", "content": prompt}],
        response_format={"type": "json_object"}
        if "JSON" in prompt
        else {"type": "text"},
        temperature=0.4,
    )
    duration_ms = int((time.monotonic() - start) * 1000)
    tokens = response.usage.total_tokens if response.usage else 0
    log_ai_call(
        action_type=action_type,
        model=settings.generation_model,
        tokens_used=tokens,
        duration_ms=duration_ms,
        material_id=material_id,
    )
    return response.choices[0].message.content or "", tokens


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
        normalized.append(
            {
                "id": str(card.get("id") or uuid.uuid4()),
                "front": front,
                "back": back,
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
    """Generate MCQs from a free-text topic (no source document).

    Uses Gemini Flash as the primary model with OpenAI gpt-4o-mini as fallback.
    """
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

    if _gemini_client is not None:
        try:
            t0 = time.monotonic()
            response = await _gemini_client.chat.completions.create(
                model="gemini-2.0-flash",
                messages=[{"role": "user", "content": prompt}],
                response_format={"type": "json_object"},
                temperature=0.7,
            )
            elapsed = time.monotonic() - t0
            raw = response.choices[0].message.content or "{}"
            questions = json.loads(_extract_json(raw)).get("questions", [])
            tokens_used = response.usage.total_tokens if response.usage else 0
            log_ai_call(
                action_type="challenge_topic_mcq",
                model="gemini-2.0-flash",
                tokens_used=tokens_used,
                duration_ms=int(elapsed * 1000),
                material_id=None,
            )
            return questions
        except Exception as exc:
            logger.warning("Gemini generation failed, falling back to OpenAI: %s", exc)

    # Fallback: OpenAI gpt-4o-mini
    t0 = time.monotonic()
    response = await _client.chat.completions.create(
        model="gpt-4o-mini",
        messages=[{"role": "user", "content": prompt}],
        response_format={"type": "json_object"},
        temperature=0.7,
    )
    elapsed = time.monotonic() - t0
    raw = response.choices[0].message.content or "{}"
    questions = json.loads(raw).get("questions", [])
    tokens_used = response.usage.total_tokens if response.usage else 0
    log_ai_call(
        action_type="challenge_topic_mcq",
        model="gpt-4o-mini",
        tokens_used=tokens_used,
        duration_ms=int(elapsed * 1000),
        material_id=None,
    )
    return questions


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
