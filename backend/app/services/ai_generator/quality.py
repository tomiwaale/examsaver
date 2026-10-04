"""
Question quality enforcement.

The generation prompt *asks* for high-yield stems, plausible distractors and
balanced options. Nothing in the prompt guarantees them — models comply most of
the time and violate the rules on a steady fraction of items. This module is the
enforcement half:

  * `validate_mcqs`     — deterministic checks, free, runs for every user.
  * `near_duplicate_key` / `is_near_duplicate` — stops reworded repeats.
  * `review_mcqs`       — an LLM critic that judges what code cannot: whether a
                          distractor is genuinely tempting and whether the
                          question is worth an examiner's time. Paid plans only.

Kept separate from `generator.py` so that module stays orchestration only.
"""
from __future__ import annotations

import json
import logging
import re
from collections import Counter
from statistics import median
from typing import Any, Iterable, Optional

logger = logging.getLogger(__name__)

# ── Deterministic validation ──────────────────────────────────────────────────

MIN_STEM_CHARS = 15
REQUIRED_OPTION_COUNT = 4

# Leading "A. " / "b) " letter tags the model bakes into option text, stripped
# before any comparison so they don't skew length or equality checks.
_OPTION_PREFIX_RE = re.compile(r"^\s*[A-Ha-h][.)]\s+")

# Options that collapse a 4-way choice into a logic puzzle. The prompt bans
# these outright ("Prohibited Choices"); this is the check behind the ban.
_BANNED_OPTION_RE = re.compile(
    r"^\s*(all|none|both|any)\s+(of\s+)?(the\s+)?(above|these|those|them)\b"
    r"|^\s*both\s+[a-d]\s+and\s+[a-d]\b"
    r"|^\s*[a-d]\s+and\s+[a-d]\s+only\b"
    r"|^\s*(all|none)\s+of\s+the\s+(answers|options|choices)\b",
    re.IGNORECASE,
)

# Stems that fail the Cover Test — a prepared student cannot answer them before
# reading the options, because they pose no actual question.
_LAZY_STEM_RE = re.compile(
    r"which\s+of\s+the\s+following\s+(is|are)\s+(true|false|correct|incorrect|not\s+true)"
    r"|which\s+of\s+the\s+following\s+statements"
    r"|which\s+statement\s+(is|are|best)"
    r"|according\s+to\s+the\s+(text|passage|document|slide|material|notes|author)"
    r"|based\s+on\s+the\s+(text|passage|document|slide)\s+above",
    re.IGNORECASE,
)

# The correct answer being conspicuously longer than every distractor is the
# best-documented giveaway in multiple-choice writing.
_LENGTH_GIVEAWAY_RATIO = 1.6
_LENGTH_GIVEAWAY_MIN_DELTA = 8

# An option far shorter than its peers reads as filler and is dismissed on
# sight, which is exactly what the Option Symmetry rule exists to prevent.
_ASYMMETRY_RATIO = 1 / 3

# Fraction of a reference's content words that must appear in the source before
# we believe the model actually quoted the document rather than inventing it.
GROUNDEDNESS_THRESHOLD = 0.6
MIN_REFERENCE_CHARS = 20

_WORD_RE = re.compile(r"[a-z0-9]+")

# Small, deliberately generic stopword list. It only needs to stop function
# words from dominating similarity scores — it is not a linguistic resource.
_STOPWORDS = frozenset(
    """
    a an the of in on at to for from by with without into onto upon over under
    and or but nor so yet if then than that this these those it its is are was
    were be been being am do does did done has have had having will would shall
    should can could may might must not no as about which who whom whose what
    when where why how all any both each few more most other some such only own
    same too very s t just
    """.split()
)


def _clean_option(value: Any) -> str:
    return _OPTION_PREFIX_RE.sub("", str(value or "")).strip()


def _normalize(text: str) -> str:
    return re.sub(r"\s+", " ", str(text or "")).strip().casefold()


def _content_words(text: str) -> set[str]:
    return {w for w in _WORD_RE.findall(str(text or "").casefold()) if w not in _STOPWORDS}


def _rejection_reason(question: Any, source_words: Optional[set[str]]) -> Optional[str]:
    """Return the reason this question should be dropped, or None to keep it."""
    if not isinstance(question, dict):
        return "shape"

    stem = str(question.get("question") or "").strip()
    if len(stem) < MIN_STEM_CHARS:
        return "shape"

    raw_options = question.get("options")
    if not isinstance(raw_options, list) or len(raw_options) != REQUIRED_OPTION_COUNT:
        return "shape"

    options = [_clean_option(o) for o in raw_options]
    if any(not o for o in options):
        return "shape"

    correct = question.get("correct_index")
    if not isinstance(correct, int) or isinstance(correct, bool):
        return "shape"
    if not 0 <= correct < REQUIRED_OPTION_COUNT:
        return "shape"

    if not str(question.get("explanation") or "").strip():
        return "shape"

    if len({_normalize(o) for o in options}) != REQUIRED_OPTION_COUNT:
        return "duplicate_options"

    if any(_BANNED_OPTION_RE.search(o) for o in options):
        return "banned_option"

    if _LAZY_STEM_RE.search(stem):
        return "lazy_stem"

    lengths = [len(o) for o in options]
    correct_len = lengths[correct]
    distractor_lengths = [n for i, n in enumerate(lengths) if i != correct]
    longest_distractor = max(distractor_lengths)
    if (
        correct_len > longest_distractor * _LENGTH_GIVEAWAY_RATIO
        and correct_len - longest_distractor >= _LENGTH_GIVEAWAY_MIN_DELTA
    ):
        return "length_giveaway"

    if min(lengths) < median(lengths) * _ASYMMETRY_RATIO:
        return "asymmetric_options"

    if source_words is not None:
        reference = str(question.get("reference") or "").strip()
        if len(reference) < MIN_REFERENCE_CHARS:
            return "ungrounded"
        ref_words = _content_words(reference)
        if not ref_words:
            return "ungrounded"
        overlap = len(ref_words & source_words) / len(ref_words)
        if overlap < GROUNDEDNESS_THRESHOLD:
            return "ungrounded"

    return None


def validate_mcqs(
    questions: Iterable[Any],
    *,
    source_text: Optional[str] = None,
) -> tuple[list[dict[str, Any]], Counter[str]]:
    """Drop questions that violate the mechanical rules the prompt asks for.

    Pass `source_text` to additionally require that each question's `reference`
    is genuinely drawn from the document — the cheapest available hallucination
    check. Omit it for topic-only generation, which has no source to quote.

    Returns the survivors plus a count of why the rest were dropped, so callers
    can log which failure modes dominate.
    """
    kept: list[dict[str, Any]] = []
    rejected: Counter[str] = Counter()
    source_words = _content_words(source_text) if source_text else None

    for question in questions:
        reason = _rejection_reason(question, source_words)
        if reason:
            rejected[reason] += 1
            continue
        kept.append(question)

    return kept, rejected


# ── Near-duplicate detection ──────────────────────────────────────────────────

NEAR_DUPLICATE_THRESHOLD = 0.75
CONTAINMENT_THRESHOLD = 0.85


def near_duplicate_key(text: Any) -> frozenset[str]:
    """Content-word set used to compare two questions for near-equivalence."""
    return frozenset(_content_words(text))


def is_near_duplicate(
    key: frozenset[str],
    seen: Iterable[frozenset[str]],
    threshold: float = NEAR_DUPLICATE_THRESHOLD,
) -> bool:
    """True when `key` restates an already-kept question.

    Two signals, because one is not enough:

    * Jaccard over content words catches straightforward rewordings.
    * Containment (overlap against the *smaller* set) catches the case Jaccard
      misses — short stems. "What is the function of the mitochondria?" reduces
      to {function, mitochondria} and "What do mitochondria do?" to
      {mitochondria}, a Jaccard of 0.5 but a containment of 1.0.

    Containment is the deliberately aggressive half: when one question's entire
    vocabulary sits inside another's, the pair is treated as redundant even if
    the longer one is more specific. In a set generated from one document that
    is nearly always the right call, and the top-up rounds refill whatever it
    removes.
    """
    if not key:
        return False
    for other in seen:
        if not other:
            continue
        overlap = len(key & other)
        if not overlap:
            continue
        if overlap / len(key | other) >= threshold:
            return True
        if overlap / min(len(key), len(other)) >= CONTAINMENT_THRESHOLD:
            return True
    return False


# ── LLM critic ────────────────────────────────────────────────────────────────

# A harsh critic response must never gut a set — the user asked for N questions
# and getting 4 back is a worse experience than getting a few mediocre ones.
MAX_REVIEW_REJECT_FRACTION = 0.4
MIN_KEEP_SCORE = 3

_REVIEW_PROMPT = """You are a strict exam board reviewer auditing draft multiple-choice questions before they reach students revising for a real exam.

Score each question from 1 to 5 on whether it deserves to be kept:
5 — excellent: tests an essential concept, every distractor is genuinely tempting, and a student must read the stem closely to separate the best answer from the near-misses.
4 — good: solid question, distractors mostly plausible.
3 — acceptable: worth keeping but unremarkable.
2 — weak: tests trivia, the wrong answers are easy to eliminate on sight, or it is hard only because of trick wording.
1 — reject: ungrounded in the source, two options are equally good answers to what the stem asks, or the correct answer is obvious without knowing the material.

Judge each question on:
- Grounded: the answer is supported by the source excerpt below, not invented.
- Plausible distractors: each wrong option is a realistic mistake a student could make — a related mechanism, a common misconception, or a closely related term. Score low if any distractor is absurd, off-topic, or filler.
- Worth asking: tests an essential concept, mechanism or definition — not slide numbers, dates, author names, or course logistics.
- One best answer: many questions are deliberately single-best-answer, with wrong options that are true or partly true but not the best answer to exactly what the stem asks. Those near-misses are what makes the question good — do not penalise them. Reject only if two options are equally good answers, or if the stem leaves out the detail needed to choose between them.
- Fair: the difficulty comes from the content, not the wording. Score low for double negatives, NOT/EXCEPT stems, or options that differ only by a trivial word.

Source excerpt:
{source}

Questions:
{questions}

Return ONLY valid JSON:
{{
  "verdicts": [
    {{"index": 0, "score": 4, "reason": "brief justification"}}
  ]
}}
Return exactly one verdict per question, using the index shown."""


def _format_for_review(questions: list[dict[str, Any]]) -> str:
    lines = []
    for i, q in enumerate(questions):
        options = [_clean_option(o) for o in q.get("options") or []]
        correct = q.get("correct_index")
        rendered = "\n".join(
            f"    {'*' if j == correct else ' '} {chr(65 + j)}. {o}"
            for j, o in enumerate(options)
        )
        lines.append(f"[{i}] {q.get('question')}\n{rendered}")
        reference = str(q.get("reference") or "").strip()
        if reference:
            lines.append(f"    reference: {reference}")
    return "\n".join(lines)


def apply_verdicts(
    questions: list[dict[str, Any]],
    verdicts: Any,
) -> tuple[list[dict[str, Any]], Counter[str]]:
    """Drop the questions the critic scored below the keep threshold.

    Separated from the LLM call so the floor logic is testable without a model.
    At most `MAX_REVIEW_REJECT_FRACTION` of the batch is dropped; when the critic
    wants to cut more, the lowest scorers go first and the rest are kept.
    """
    rejected: Counter[str] = Counter()
    if not questions:
        return [], rejected

    scores: dict[int, int] = {}
    if isinstance(verdicts, list):
        for verdict in verdicts:
            if not isinstance(verdict, dict):
                continue
            index = verdict.get("index")
            score = verdict.get("score")
            if isinstance(index, int) and isinstance(score, (int, float)):
                if 0 <= index < len(questions):
                    scores[index] = int(score)

    # A question the critic didn't rule on is kept — silence is not a rejection.
    failing = sorted(
        (i for i, s in scores.items() if s < MIN_KEEP_SCORE),
        key=lambda i: scores[i],
    )
    max_drops = int(len(questions) * MAX_REVIEW_REJECT_FRACTION)
    dropped = set(failing[:max_drops])

    if len(failing) > max_drops:
        rejected["review_floor_kept"] += len(failing) - max_drops

    kept = [q for i, q in enumerate(questions) if i not in dropped]
    rejected["review_score"] += len(dropped)
    return kept, rejected


async def review_mcqs(
    questions: list[dict[str, Any]],
    source_excerpt: str,
    *,
    chat,
    model_chain: Optional[list[str]] = None,
    user_id: Optional[str] = None,
    material_id: Optional[str] = None,
) -> tuple[list[dict[str, Any]], Counter[str]]:
    """Have the model audit its own output and drop the questions that fail.

    `chat` is injected (rather than imported) to keep this module free of a
    circular dependency on `generator`. A failed review is not fatal: the
    questions passed the deterministic checks already, so on error we return
    them untouched rather than denying the user their quiz.
    """
    if not questions:
        return [], Counter()

    prompt = _REVIEW_PROMPT.format(
        source=source_excerpt,
        questions=_format_for_review(questions),
    )

    try:
        raw, _tokens = await chat(
            prompt,
            "review_mcqs",
            material_id,
            temperature=0.0,
            user_id=user_id,
            model_chain=model_chain,
        )
        payload = json.loads(raw)
    except Exception as exc:
        logger.warning("MCQ review failed, keeping unreviewed batch: %s", exc)
        return questions, Counter()

    verdicts = payload.get("verdicts") if isinstance(payload, dict) else None
    return apply_verdicts(questions, verdicts)
