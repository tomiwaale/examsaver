"""
One turn of a clerking, wherever it arrives from.

The HTTP endpoint and the LiveKit voice worker both need this, and two
implementations would drift — with marks on the line. So the turn lives here and
both callers delegate.

The ordering is the containment and it has one rule: THE SCORING-RELEVANT WRITE
HAPPENS BEFORE THE MODEL CALL. Match, credit, commit; only then render a reply.
A model that fails or a connection that drops loses prose and never credit.
"""
from __future__ import annotations

import logging
from dataclasses import dataclass, field
from typing import Any, Optional

from . import classifier, navigation, patient
from .library import LoadedCase

logger = logging.getLogger(__name__)

# Circuit breakers, not meters. Hitting one advances the phase rather than
# refusing: cost stops climbing and the student is still marked on what they did.
MAX_TURNS_PER_SESSION = 120
MAX_LLM_CALLS_PER_SESSION = 90

BREAKER_LINE = "The consultant is waiting. Wrap up what you have and present the case."


@dataclass
class TurnOutcome:
    reply: patient.Reply
    matched: list[dict[str, Any]] = field(default_factory=list)
    matched_rubric: dict[str, Any] = field(default_factory=dict)
    penalties: list[dict[str, Any]] = field(default_factory=list)
    match_source: str = "none"
    advanced_to: Optional[str] = None

    @property
    def leaked(self) -> bool:
        return self.reply.leaked


def credit(
    matched_rubric: dict,
    penalties: list,
    rubric_id: str,
    confidence: float,
    utterance: str,
    loaded: LoadedCase,
) -> None:
    """Record coverage, or a penalty.

    Additive across the session: a miss on turn four is recoverable on turn
    twenty, and a better-matched restatement replaces a weaker one.
    """
    kind = loaded.rubric.kind(rubric_id)
    if kind in ("harmful", "wasteful"):
        if not any(p.get("rubric_id") == rubric_id for p in penalties):
            penalties.append({"rubric_id": rubric_id,
                              "reason": "requested during the session"})
        return
    prior = (matched_rubric or {}).get(rubric_id) or {}
    if confidence > float(prior.get("confidence") or 0):
        matched_rubric[rubric_id] = {
            "confidence": round(confidence, 3),
            "evidence": utterance[:300],
        }


async def take_turn(
    utterance: str,
    loaded: LoadedCase,
    phase: str,
    matched_rubric: dict,
    penalties: list,
    *,
    chat,
    patient_model_chain: Optional[list[str]] = None,
    classifier_model_chain: Optional[list[str]] = None,
    user_id: Optional[str] = None,
    scope_to_phase: bool = False,
    llm_calls_used: int = 0,
) -> TurnOutcome:
    """Match, credit and answer. Mutates `matched_rubric` and `penalties` in place.

    Persistence is the caller's job: HTTP writes rows, the voice worker writes
    the same rows from a different process, and neither belongs in here.
    """
    # "That's all for the bio-data, let's move on." Checked before matching,
    # because it is an instruction to the examination rather than a question to
    # the patient, and because a section name inside it ("move to the drug
    # history") would otherwise match drug-history cues and credit marks the
    # student never earned.
    #
    # Nothing is credited and no model is called on this path. See navigation
    # for why the intent is matched by table rather than by a model.
    intent = navigation.advance_intent(utterance)
    if intent is not None:
        target = navigation.next_phase(phase) if intent == navigation.NEXT else intent
        if target and target != phase:
            return TurnOutcome(
                reply=patient.Reply(navigation.moved_line(target), "verbatim", "system"),
                matched_rubric=matched_rubric,
                penalties=penalties,
                advanced_to=target,
            )
        # Asking to move on from the last section is not a mistake, it just has
        # nowhere to go. Say so rather than letting the patient field it and
        # answer "I don't know about that one".
        return TurnOutcome(
            reply=patient.Reply(navigation.END_OF_CLERKING_LINE, "verbatim", "system"),
            matched_rubric=matched_rubric,
            penalties=penalties,
        )

    hits = loaded.matcher.match(utterance, phases=[phase] if scope_to_phase else None)
    source = "cue" if hits else "none"

    if not hits:
        # The constrained fallback, and only when cues missed. It returns rubric
        # ids rather than content ids, so it can credit a mark but can never make
        # the patient say anything.
        found = await classifier.classify(
            utterance, loaded.rubric, phase,
            chat=chat, model_chain=classifier_model_chain,
            user_id=user_id, case_id=loaded.case_id,
        )
        if found:
            source = "classifier"
        for item in found:
            credit(matched_rubric, penalties, item.item_id, item.confidence,
                   utterance, loaded)

    matched_out = []
    for hit in hits:
        rubric_id = loaded.rubric_id_for(hit.content_id)
        if rubric_id:
            credit(matched_rubric, penalties, rubric_id, hit.confidence,
                   utterance, loaded)
        matched_out.append({
            "content_id": hit.content_id,
            "rubric_id": rubric_id,
            "tier": hit.tier,
            "confidence": round(hit.confidence, 3),
        })

    reply = await patient.render(
        utterance, hits, loaded.content, loaded.persona, loaded.lexicon(phase),
        chat=chat, model_chain=patient_model_chain,
        user_id=user_id, case_id=loaded.case_id,
        allow_model=llm_calls_used < MAX_LLM_CALLS_PER_SESSION,
    )

    return TurnOutcome(
        reply=reply,
        matched=matched_out,
        matched_rubric=matched_rubric,
        penalties=penalties,
        match_source=source,
    )


def breaker_tripped(turn_count: int) -> bool:
    return turn_count >= MAX_TURNS_PER_SESSION


def next_phase_after_breaker(phase: str) -> str:
    return "presentation" if phase != "presentation" else "viva"
