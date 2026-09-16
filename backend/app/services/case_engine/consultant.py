"""
The consultant: the student presents, and gets grilled.

This is the half of a Nigerian long case that is actually examined. The
clerking earns the marks; the viva is where a candidate finds out whether they
understood what they collected. It is also the only surface in this feature
where quality is PERCEIVED rather than enforced — the patient is boxed in by
the leak check and the classifier by a closed enum, so a weaker model degrades
gracefully there, while a flat or incurious consultant is the thing students
will judge the whole product on. Hence the tier up.

WHAT THE CONSULTANT KNOWS, AND WHAT IT MUST NOT.

It sees the case, the viva bank with model answers, and — this is the point —
WHICH MUST-ASK ITEMS THE STUDENT MISSED. That coverage map is what lets it ask
the question a real consultant asks: "you never asked what he took before he
came. Why does that matter?" No other feature in the app can do that, and it
falls straight out of the scorer already existing.

It must not see accept_if/reject_if. Those are the marking scheme, the
consultant streams straight to the student, and a model that can see what earns
the mark will hand it over. `section_for_phase` strips them; the judge gets them
separately and emits verdicts rather than prose.

QUESTION SELECTION IS DETERMINISTIC. The model voices and reacts; it does not
choose. Gaps first, in rubric weight order, then the authored bank. A model
picking its own questions drifts toward whatever it finds interesting, which is
not the same as what the student needs to be asked, and makes two runs of the
same case incomparable.
"""
from __future__ import annotations

import logging
from dataclasses import dataclass
from typing import Any, Optional

from .blueprint import Rubric

logger = logging.getLogger(__name__)

ACTION_TYPE = "case_consultant"
MAX_OUTPUT_TOKENS = 420

# A viva is questions, not a lecture. Past this the consultant is teaching
# rather than examining, and the student stops being the one under pressure.
MAX_REPLY_CHARS = 700

# How many questions before the consultant winds up. Six is a realistic short
# viva and keeps the session inside its call budget.
DEFAULT_QUESTION_COUNT = 6

# Gap questions are the differentiated ones, but a viva made only of "you didn't
# ask X" is a telling-off rather than an examination.
MAX_GAP_QUESTIONS = 3

# How many covered / missed items to name in the system prompt. Enough to be
# useful, short enough that the list does not drown the instructions.
COVERAGE_LIMIT = 18

OPENING = "Right. Present your case to me, please."

_SYSTEM = """You are a consultant examining a final-year medical student on a long case in a Nigerian teaching hospital.

The case:
{case}

What the student did and did not do:
{coverage}

How to behave:
- Ask ONE question at a time. Wait for the answer.
- Be brisk and courteous. You are busy but not cruel.
- Probe the answer you were given. If it is vague, push once: "why?", "such as?".
- If the student is plainly wrong, correct them briefly and move on. Do not
  argue and do not lecture.
- Two or three sentences at most. You are examining, not teaching.
- Never tell the student their score, their marks, or how they are doing.
- Never say which questions are coming.
"""

_ASK = """Ask the student this, in your own words, as you would at the bedside:

{question}

{context}"""

_REACT = """The student has just said:
"{answer}"

The answer you were looking for:
{model_answer}

React in one or two sentences, then stop. Do not ask the next question."""


@dataclass(frozen=True)
class VivaQuestion:
    id: str
    question: str
    model_answer: str
    kind: str          # 'gap' | 'bank'
    rubric_id: Optional[str] = None

    def as_dict(self) -> dict[str, Any]:
        return {"id": self.id, "question": self.question, "kind": self.kind,
                "rubric_id": self.rubric_id}


def plan_questions(
    blueprint: dict,
    rubric: Rubric,
    matched: dict[str, Any],
    *,
    limit: int = DEFAULT_QUESTION_COUNT,
) -> list[VivaQuestion]:
    """Choose the viva, deterministically.

    Gaps first and heaviest first, because the mark a student lost is the thing
    they most need to be asked about — and capped, because a viva made entirely
    of omissions is a telling-off. The authored bank fills the rest in document
    order, so two students get comparable vivas.
    """
    credited = set(matched or {})

    gaps = sorted(
        (
            item for item in rubric.items.values()
            if item.get("kind") == "must_ask"
            and item.get("id") not in credited
            and item.get("phase") not in ("summary", "differential", "management", "viva")
        ),
        key=lambda i: (-float(i.get("weight") or 0), i.get("id") or ""),
    )

    out: list[VivaQuestion] = []
    for item in gaps[:MAX_GAP_QUESTIONS]:
        label = (item.get("label") or "").rstrip(".")
        # Quoted as a checklist line rather than folded into the sentence.
        # Rubric labels are written in the past tense ("Examined the scrotum and
        # testes"), so "You did not {label}" produces "You did not examined…".
        # This wording is what a student actually reads whenever the model is
        # unavailable, so it has to stand on its own.
        out.append(VivaQuestion(
            id=f"gap_{item['id']}",
            question=(
                f'I did not hear you cover this — "{label}". '
                "Why would that have mattered in this patient?"
            ),
            model_answer=(
                f'The student should acknowledge the omission — "{label}" — and '
                "explain why it matters in this case."
            ),
            kind="gap",
            rubric_id=item["id"],
        ))

    for entry in blueprint.get("viva") or []:
        if len(out) >= limit:
            break
        if isinstance(entry, dict) and entry.get("question"):
            out.append(VivaQuestion(
                id=entry.get("id") or f"viva_{len(out)}",
                question=entry["question"],
                model_answer=entry.get("model_answer") or "",
                kind="bank",
            ))

    return out[:limit]


def build_system(case_section: dict, rubric: Rubric, matched: dict[str, Any]) -> str:
    """The consultant's whole world.

    `case_section` comes from `section_for_phase(bp, "viva")`, which has already
    stripped accept_if/reject_if. Nothing here re-adds them.
    """
    credited = set(matched or {})
    asked, missed = [], []
    for item in rubric.items.values():
        if item.get("kind") != "must_ask":
            continue
        (asked if item["id"] in credited else missed).append(item)

    # Ordered by weight, and truncated by weight. Sorting the LABELS
    # alphabetically and cutting at a limit is silently biased: every "Asked…"
    # item sorts before every "Examined…" one, so the consultant would never
    # learn about a missed examination — including the scrotal exam, which is
    # the one omission this case exists to punish.
    def by_weight(items):
        return [
            i.get("label") or i["id"]
            for i in sorted(items, key=lambda x: (-float(x.get("weight") or 0),
                                                  x.get("id") or ""))
        ]

    coverage = []
    if not credited:
        # Materially different from a bad clerking, and the consultant should
        # know: a student who presents without having clerked at all needs to be
        # sent back, not quizzed on omissions.
        coverage.append("They have not clerked the patient at all.")
    if asked:
        coverage.append("They covered: " + "; ".join(by_weight(asked)[:COVERAGE_LIMIT]) + ".")
    if missed:
        coverage.append(
            "They did NOT cover: " + "; ".join(by_weight(missed)[:COVERAGE_LIMIT]) + ".")
    if not coverage:
        coverage.append("They have not clerked the patient yet.")

    lines = []
    for entry in case_section.get("viva") or []:
        if isinstance(entry, dict) and entry.get("question"):
            lines.append(f"- {entry['question']}")
            if entry.get("model_answer"):
                lines.append(f"  (expected: {entry['model_answer']})")

    return _SYSTEM.format(
        case="\n".join(lines) or "- (no authored questions)",
        coverage="\n".join(coverage),
    )


async def ask(
    question: VivaQuestion,
    system: str,
    *,
    chat,
    model_chain: Optional[list[str]] = None,
    user_id: Optional[str] = None,
    case_id: Optional[str] = None,
    context: str = "",
) -> str:
    """Voice one question. Falls back to the authored wording, never to silence."""
    try:
        text, _tokens = await chat(
            system + "\n\n" + _ASK.format(question=question.question, context=context),
            action_type=ACTION_TYPE,
            material_id=case_id,
            user_id=user_id,
            temperature=0.6,
            json_output=False,
            model_chain=model_chain,
            max_output_tokens=MAX_OUTPUT_TOKENS,
        )
    except Exception:
        logger.warning("consultant unavailable; asking the authored question",
                       exc_info=True)
        return question.question

    return _clean(text) or question.question


async def react(
    answer: str,
    question: VivaQuestion,
    system: str,
    *,
    chat,
    model_chain: Optional[list[str]] = None,
    user_id: Optional[str] = None,
    case_id: Optional[str] = None,
) -> str:
    """React to what the student said.

    Reaction is separate from asking so the consultant cannot skip ahead: a
    single call that both reacts and asks lets the model choose the next
    question, and question selection is deterministic on purpose.

    A failed reaction is not fatal. The viva moves on — losing a sentence of
    prose costs nothing, and the student's answer is already persisted and will
    be judged whatever happens here.
    """
    try:
        text, _tokens = await chat(
            system + "\n\n" + _REACT.format(
                answer=(answer or "").replace('"', "'").strip()[:1200],
                model_answer=question.model_answer or "(none recorded)"),
            action_type=ACTION_TYPE,
            material_id=case_id,
            user_id=user_id,
            temperature=0.5,
            json_output=False,
            model_chain=model_chain,
            max_output_tokens=MAX_OUTPUT_TOKENS,
        )
    except Exception:
        logger.warning("consultant reaction unavailable", exc_info=True)
        return ""

    return _clean(text)


def _clean(text: Any) -> str:
    if not isinstance(text, str):
        return ""
    text = text.strip().strip('"')
    if len(text) > MAX_REPLY_CHARS:
        # Trim to the last sentence that fits rather than mid-word.
        cut = text[:MAX_REPLY_CHARS]
        stop = max(cut.rfind("."), cut.rfind("?"), cut.rfind("!"))
        text = cut[: stop + 1] if stop > 80 else cut.rstrip() + "…"
    return text
