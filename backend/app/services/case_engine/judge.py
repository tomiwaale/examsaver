"""
The judge: accept or reject free text against phrasings a doctor wrote.

Pure ID matching cannot grade a differential's justification, a management
plan's narrative, or a viva answer, and shipping it that way would feel stupid
to a good student. This is the channel that can — kept as small and as boxed-in
as the job allows.

IT RULES, IT DOES NOT SCORE. Every verdict is a boolean against an authored
`accept_if` / `reject_if` list. The model never sees a weight and never emits a
number; `scoring.py` turns verdicts into marks, applies the harshness floor, and
caps the whole channel.

THE PHRASINGS ARE THE RUBRIC. The judge is asked "did they say something like
this?", never "was this a good answer?". The difference is the entire safety
argument: the first is a reading-comprehension question a model is good at, the
second is a clinical judgement it is not, and only the first can be checked by a
doctor in advance.

ONE CALL for every judged item, because the floor in `scoring.apply` is a
fraction of what was ruled on and needs the whole set to be meaningful.

A failed judge is NOT fatal. The verdicts are one channel of a score that has
another; losing them costs the student the judged marks for items nobody ruled
on, which `scoring` then treats as accepts. Losing the session costs everything.
"""
from __future__ import annotations

import json
import logging
from dataclasses import dataclass
from typing import Any, Optional

from google.genai import types

logger = logging.getLogger(__name__)

ACTION_TYPE = "case_judge"
MAX_OUTPUT_TOKENS = 1200

# Below this the judge is guessing, and a guess that rejects costs a student
# marks they may well have earned. Reported so the floor in scoring can reverse
# the least confident rejections first.
MIN_CONFIDENCE = 0.55

_PROMPT = """You are marking a medical student's written answers against a marking scheme a consultant wrote.

For each item below, decide ONE thing: did the student say something that means
what the scheme says, in their own words?

You are NOT judging whether it was a good answer. You are checking whether it
matches. Those are different questions and only the second one is yours.

{items}

Rules:
- `accepted` is true if the student's answer covers what "Accept if" describes.
- `accepted` is false if it plainly matches something under "Reject if", or if
  it does not address the item at all.
- Paraphrase counts. Different words meaning the same thing is an accept.
- Partial is an accept if the substance is there. Do not demand completeness.
- When you genuinely cannot tell, accept it and give a low confidence. A student
  wrongly marked down never finds out; a student wrongly let through loses
  nothing they earned.
- `reason` is one short sentence, addressed to the student, saying what was
  missing or what was good. They will read it.
"""


@dataclass(frozen=True)
class Verdict:
    item_id: str
    accepted: bool
    confidence: float
    reason: str

    def as_dict(self) -> dict[str, Any]:
        return {
            "item_id": self.item_id,
            "accepted": self.accepted,
            "confidence": round(self.confidence, 3),
            "reason": self.reason,
        }


def response_schema(item_ids: list[str]) -> types.Schema:
    return types.Schema(
        type=types.Type.OBJECT,
        properties={
            "verdicts": types.Schema(
                type=types.Type.ARRAY,
                items=types.Schema(
                    type=types.Type.OBJECT,
                    properties={
                        "id": types.Schema(type=types.Type.STRING, enum=item_ids),
                        "accepted": types.Schema(type=types.Type.BOOLEAN),
                        "confidence": types.Schema(type=types.Type.NUMBER),
                        "reason": types.Schema(type=types.Type.STRING),
                    },
                    required=["id", "accepted", "confidence", "reason"],
                    property_ordering=["id", "accepted", "confidence", "reason"],
                ),
            )
        },
        required=["verdicts"],
    )


def build_prompt(items: list[dict], answers: dict[str, str]) -> str:
    """One block per judged item: the scheme, then what the student wrote."""
    blocks = []
    for item in items:
        answer = (answers.get(item["id"]) or "").strip()
        lines = [f'ITEM {item["id"]} — {item.get("label") or item["id"]}']
        accept = item.get("accept_if") or []
        reject = item.get("reject_if") or []
        if accept:
            lines.append("Accept if the student:")
            lines += [f"  - {a}" for a in accept]
        if reject:
            lines.append("Reject if the student:")
            lines += [f"  - {r}" for r in reject]
        lines.append("The student wrote:")
        lines.append(f'  "{answer[:2500] or "(nothing)"}"')
        blocks.append("\n".join(lines))
    return _PROMPT.format(items="\n\n".join(blocks))


def parse(payload: Any, allowed: set[str]) -> list[Verdict]:
    """Turn the model's answer into verdicts, dropping anything unusable.

    Unparseable output yields NO verdicts rather than rejections. Silence is
    treated as an accept downstream, so a broken judge is generous — which is
    the direction an uncertain marker should fail in.
    """
    try:
        data = json.loads(payload) if isinstance(payload, str) else payload
    except (TypeError, ValueError):
        logger.warning("case judge returned unparseable JSON")
        return []

    rows = (data or {}).get("verdicts") if isinstance(data, dict) else None
    if not isinstance(rows, list):
        return []

    out: list[Verdict] = []
    seen: set[str] = set()
    for row in rows:
        if not isinstance(row, dict):
            continue
        item_id = row.get("id")
        # Re-checked in Python: the schema's enum is advisory on some model
        # versions, exactly as in the classifier.
        if item_id not in allowed or item_id in seen:
            continue
        accepted = row.get("accepted")
        if not isinstance(accepted, bool):
            continue
        try:
            confidence = float(row.get("confidence"))
        except (TypeError, ValueError):
            confidence = 0.0

        # A rejection the judge is unsure of is not a rejection. Converted to an
        # accept here rather than dropped, so the student gets the benefit and
        # the reason still reaches the report.
        if not accepted and confidence < MIN_CONFIDENCE:
            accepted = True

        seen.add(item_id)
        out.append(Verdict(
            item_id=item_id,
            accepted=accepted,
            confidence=max(0.0, min(confidence, 1.0)),
            reason=str(row.get("reason") or "").strip()[:400],
        ))
    return out


async def judge(
    judged_items: list[dict],
    answers: dict[str, str],
    *,
    chat,
    model_chain: Optional[list[str]] = None,
    user_id: Optional[str] = None,
    case_id: Optional[str] = None,
) -> list[Verdict]:
    """Rule on every judged item the student submitted something for.

    Items with no answer are not sent: there is nothing to read, and
    `scoring.score_session` already declines to credit an unsubmitted item.
    """
    live = [
        item for item in judged_items
        if isinstance(item, dict) and item.get("id")
        and (answers.get(item["id"]) or "").strip()
    ]
    if not live:
        return []

    try:
        payload, _tokens = await chat(
            build_prompt(live, answers),
            action_type=ACTION_TYPE,
            material_id=case_id,
            user_id=user_id,
            temperature=0.0,
            json_output=True,
            response_schema=response_schema([i["id"] for i in live]),
            model_chain=model_chain,
            max_output_tokens=MAX_OUTPUT_TOKENS,
        )
    except Exception:
        logger.warning("case judge unavailable; scoring without its channel",
                       exc_info=True)
        return []

    return parse(payload, {i["id"] for i in live})
