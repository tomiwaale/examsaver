"""
The constrained fallback: which rubric items did this utterance cover?

Cue matching handles most turns for free and cannot confabulate. This module
takes the rest — a student phrasing a question in a way no author anticipated,
or a transcript the recogniser damaged past the matcher's tolerance.

IT IS A CLASSIFIER, NOT A GRADER. It returns ids from a closed list and an
evidence span; every weight, cap and percentage happens in `scoring.py`. The
model never sees a mark and never emits a number that reaches one.

FOUR CONSTRAINTS, because the error budget is asymmetric. A false negative is
recoverable — the student rephrases and is credited. A false positive is not:
they are marked for a question they never asked and never find out.

  closed enum      `response_schema` restricts the ids, and the result is
                   re-checked in Python because the schema is advisory on some
                   model versions (the same caveat `_mcq_response_schema`
                   records).
  evidence span    the model must quote the words it matched on, and the quote
                   must actually appear in the utterance. This is what kills a
                   confabulated match specifically: inventing an id is easy,
                   inventing an id AND a verbatim quote that happens to be
                   present is not.
  confidence floor anything under MIN_CONFIDENCE is dropped here as well as in
                   the scorer, so the rule is visible on both sides.
  max 3 items      a rambling turn cannot sweep a phase.

The prompt sees ids and labels only — never weights, never kinds. A model that
can see one item is worth four marks and its neighbour one will reach for the
four, and the bias is invisible because both are legal ids.
"""
from __future__ import annotations

import json
import logging
from dataclasses import dataclass
from typing import Any, Optional

from google.genai import types

from .blueprint import Rubric, normalise

logger = logging.getLogger(__name__)

MIN_CONFIDENCE = 0.60
MAX_ITEMS = 3
MAX_OUTPUT_TOKENS = 256

# Long enough that a quote is evidence rather than a coincidence, short enough
# that a three-word question still qualifies.
MIN_EVIDENCE_CHARS = 6

ACTION_TYPE = "case_classify"

_PROMPT = """You are labelling one thing a medical student said while clerking a patient.

Decide which of the checklist items below, if any, the student COVERED.

Checklist:
{checklist}

The student said:
"{utterance}"

Rules:
- Only use ids from the checklist. Never invent one.
- Return an item only if the student actually asked or requested that thing.
  Mentioning a word in passing is not asking. "My name is Doctor Bola" does not
  ask for the patient's name.
- `evidence` must be copied word-for-word from what the student said.
- `confidence` is how sure you are, from 0 to 1.
- If nothing was covered, return an empty list. That is a normal answer and is
  much better than a guess.
- Return at most {max_items} items.
"""


@dataclass(frozen=True)
class Classification:
    item_id: str
    confidence: float
    evidence: str

    def as_dict(self) -> dict[str, Any]:
        return {
            "item_id": self.item_id,
            "confidence": round(self.confidence, 3),
            "evidence": self.evidence,
        }


def response_schema(item_ids: list[str]) -> types.Schema:
    """Constrain the output to the ids of THIS phase.

    An enum rather than a free string: the model is structurally unable to name
    an item that does not exist, rather than merely asked not to.
    """
    return types.Schema(
        type=types.Type.OBJECT,
        properties={
            "items": types.Schema(
                type=types.Type.ARRAY,
                items=types.Schema(
                    type=types.Type.OBJECT,
                    properties={
                        "id": types.Schema(type=types.Type.STRING, enum=item_ids),
                        "evidence": types.Schema(type=types.Type.STRING),
                        "confidence": types.Schema(type=types.Type.NUMBER),
                    },
                    required=["id", "evidence", "confidence"],
                    property_ordering=["id", "evidence", "confidence"],
                ),
            )
        },
        required=["items"],
    )


def build_prompt(rubric: Rubric, phase: str, utterance: str) -> str:
    lines = [
        f"- {row['id']}: {row['label']}"
        for row in rubric.digest_for_phase(phase)
    ]
    return _PROMPT.format(
        checklist="\n".join(lines),
        utterance=utterance.replace('"', "'").strip(),
        max_items=MAX_ITEMS,
    )


def parse(payload: str, allowed: set[str], utterance: str) -> list[Classification]:
    """Turn the model's answer into credited items, dropping anything unproven.

    Pure, so the gates below are testable without a model — which matters,
    because they are the whole reason this module is safe to call.
    """
    try:
        data = json.loads(payload) if isinstance(payload, str) else payload
    except (TypeError, ValueError):
        logger.warning("case classifier returned unparseable JSON")
        return []

    rows = (data or {}).get("items") if isinstance(data, dict) else None
    if not isinstance(rows, list):
        return []

    haystack = normalise(utterance)
    out: list[Classification] = []
    seen: set[str] = set()

    for row in rows:
        if not isinstance(row, dict):
            continue

        item_id = row.get("id")
        # Re-checked in Python: the schema's enum is advisory on some model
        # versions, exactly as the MCQ schema's array bounds are.
        if item_id not in allowed or item_id in seen:
            continue

        try:
            confidence = float(row.get("confidence"))
        except (TypeError, ValueError):
            continue
        if confidence < MIN_CONFIDENCE:
            continue

        evidence = row.get("evidence")
        if not isinstance(evidence, str) or len(evidence.strip()) < MIN_EVIDENCE_CHARS:
            continue
        # The quote has to be really there. A model can invent an id; inventing
        # an id AND a span that appears verbatim in the utterance is a different
        # proposition.
        if normalise(evidence) not in haystack:
            continue

        seen.add(item_id)
        out.append(Classification(item_id, min(confidence, 1.0), evidence.strip()))
        if len(out) >= MAX_ITEMS:
            break

    return out


async def classify(
    utterance: str,
    rubric: Rubric,
    phase: str,
    *,
    chat,
    model_chain: Optional[list[str]] = None,
    user_id: Optional[str] = None,
    case_id: Optional[str] = None,
) -> list[Classification]:
    """Classify one utterance. `chat` is injected, per the `quality.py` rule.

    Never raises. A classifier that fails costs the student credit for one
    question they can ask again; a classifier that takes down the turn costs
    them the session.
    """
    allowed = rubric.ids_for_phase(phase)
    if not allowed or not (utterance or "").strip():
        return []

    try:
        payload, _tokens = await chat(
            build_prompt(rubric, phase, utterance),
            action_type=ACTION_TYPE,
            material_id=case_id,
            user_id=user_id,
            temperature=0.0,
            json_output=True,
            response_schema=response_schema(list(allowed)),
            model_chain=model_chain,
            max_output_tokens=MAX_OUTPUT_TOKENS,
        )
    except Exception:
        logger.warning("case classifier unavailable for phase %s", phase, exc_info=True)
        return []

    return parse(payload, set(allowed), utterance)
