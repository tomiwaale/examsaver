"""
Rendering what the patient says.

The model's entire job here is to put authored facts into this patient's mouth
in this patient's words. It is handed the facts the student just elicited and
nothing else — not the diagnosis, not the rest of the case, not the marking
scheme — and what comes back is checked before anyone sees it.

THREE PATHS, and the cheapest is the commonest:

  verbatim   exactly one fact matched and it has authored speech. Return it
             as written. No model call, no leak risk, no latency, and the
             audio for it was generated at publish time. This is the majority
             of turns by design, not a shortcut.
  model      several facts matched, or the phrasing needs joining. One call,
             then the leak check.
  template   the model leaked, or was unavailable. Fall back to the authored
             text and record it. NEVER RETRY — a retry is another sample from
             the same distribution and another chance to leak, at twice the
             cost, and the safe answer was already in hand.

That fallback is the reason `patient_says` is a required field on every fact:
there must always be something safe to say.

The patient also holds a line the prompt cannot be trusted with alone. Asked
something the case does not cover, they say so — they do not help. A patient who
fills in gaps is a patient who invents findings, and the student is marked on
what they elicited, so a helpful patient also corrupts the score.
"""
from __future__ import annotations

import logging
from dataclasses import dataclass
from typing import Any, Optional

from .lexicon import Lexicon
from .matcher import Match

logger = logging.getLogger(__name__)

ACTION_TYPE = "case_patient"
MAX_OUTPUT_TOKENS = 220

# Replies are one to three sentences. A patient who monologues is answering
# questions the student did not ask, and every extra sentence is another chance
# to assert something the case does not support.
MAX_REPLY_CHARS = 420

# What the patient says when nothing matched. Authored here rather than
# generated, because the one moment you least want a model improvising is the
# moment it has no facts to work from.
UNKNOWN_REPLY = "I don't know about that one, doctor."
DEFAULT_NEGATIVE = "No, nothing like that."

_SYSTEM = """You are a patient being clerked by a medical student. Answer in character.

Who you are:
{persona}

The ONLY things you know:
{facts}

How to answer:
- Say the facts above in your own words, the way this patient speaks.
- One to three short sentences. You are unwell; you do not give speeches.
- Answer ONLY what was asked. Do not volunteer anything else.
- If you are asked something not in the list above, say you do not know or that
  it is not the case. Never invent a symptom, a number, a date or a drug.
- You do not know what is wrong with you. Never name a diagnosis.
- If the student uses a medical word you would not know, ask what it means
  instead of guessing.
"""

_TURN = 'The student asks: "{utterance}"\n\nAnswer as the patient, in character.'


@dataclass(frozen=True)
class Reply:
    text: str
    source: str            # 'verbatim' | 'model' | 'template' | 'fallback'
    who: str = "patient"   # 'patient' | 'examiner'
    leaked: bool = False
    leak_kinds: tuple[str, ...] = ()

    def as_dict(self) -> dict[str, Any]:
        return {
            "text": self.text,
            "source": self.source,
            "who": self.who,
            "leaked": self.leaked,
            "leak_kinds": list(self.leak_kinds),
        }


def facts_for(matches: list[Match], content: dict[str, dict]) -> list[dict]:
    """The authored facts behind a set of matches, in match order."""
    out = []
    for match in matches:
        entry = content.get(match.content_id)
        if entry:
            out.append(entry)
    return out


def verbatim_reply(entry: dict) -> Optional[Reply]:
    """The authored answer, if this entry has one.

    Examination findings and investigation results come back through here too,
    spoken by the examiner rather than the patient: they are read out exactly as
    written, and no model is involved on either the request or the result side.
    """
    if entry.get("patient_says"):
        return Reply(entry["patient_says"], "verbatim", "patient")
    if entry.get("finding"):
        return Reply(entry["finding"], "verbatim", "examiner")
    if entry.get("result"):
        label = entry.get("label") or "Result"
        return Reply(f"{label}: {entry['result']}", "verbatim", "examiner")
    return None


def _fallback(facts: list[dict]) -> Reply:
    """Authored text for a rejected or unavailable model turn."""
    for entry in facts:
        reply = verbatim_reply(entry)
        if reply:
            return Reply(reply.text, "template", reply.who)
    return Reply(DEFAULT_NEGATIVE, "template", "patient")


def build_system(persona: dict | None, facts: list[dict]) -> str:
    """The patient's whole world for one turn.

    Only the matched facts go in — not the phase, not the case. A model that can
    see the next question's answer will offer it, and the student is marked on
    what they elicited.
    """
    lines = []
    for entry in facts:
        said = entry.get("patient_says") or entry.get("finding") or entry.get("result")
        if said:
            lines.append(f"- {said}")

    persona_lines = []
    for key in ("register", "affect", "education", "jargon_response"):
        value = (persona or {}).get(key)
        if value:
            persona_lines.append(f"- {value}")

    return _SYSTEM.format(
        persona="\n".join(persona_lines) or "- An ordinary patient, plainly spoken.",
        facts="\n".join(lines) or "- (nothing; say you do not know)",
    )


async def render(
    utterance: str,
    matches: list[Match],
    content: dict[str, dict],
    persona: dict | None,
    lexicon: Lexicon,
    *,
    chat,
    model_chain: Optional[list[str]] = None,
    user_id: Optional[str] = None,
    case_id: Optional[str] = None,
    allow_model: bool = True,
) -> Reply:
    """Produce the patient's reply for one student turn."""
    facts = facts_for(matches, content)

    if not facts:
        return Reply(UNKNOWN_REPLY, "fallback", "patient")

    # An examination finding or an investigation result is read back exactly as
    # written, always. There is nothing for a model to add and everything for it
    # to get wrong.
    if facts[0].get("finding") or facts[0].get("result"):
        return verbatim_reply(facts[0]) or _fallback(facts)

    if not allow_model:
        # The session's LLM budget is spent. This has to cover EVERY path out of
        # here, not just the single-fact one — a breaker that still calls the
        # model when two facts matched is not a breaker. Authored text is always
        # available, which is what makes stopping safe.
        return verbatim_reply(facts[0]) or _fallback(facts)

    if len(facts) == 1:
        # One fact with authored speech needs no model: the words already exist,
        # the audio for them was generated at publish time, and rendering would
        # only add cost, latency and risk.
        authored = verbatim_reply(facts[0])
        if authored:
            return authored

    try:
        text, _tokens = await chat(
            build_system(persona, facts) + "\n\n" + _TURN.format(
                utterance=utterance.replace('"', "'").strip()),
            action_type=ACTION_TYPE,
            material_id=case_id,
            user_id=user_id,
            temperature=0.5,
            json_output=False,
            model_chain=model_chain,
            max_output_tokens=MAX_OUTPUT_TOKENS,
        )
    except Exception:
        logger.warning("patient renderer unavailable; falling back to authored text",
                       exc_info=True)
        return _fallback(facts)

    text = (text or "").strip().strip('"')
    if not text:
        return _fallback(facts)

    if len(text) > MAX_REPLY_CHARS:
        # Over-long means it answered more than was asked. Cheaper and safer to
        # take the authored line than to trim mid-sentence.
        logger.info("patient reply over %d chars; using authored text", MAX_REPLY_CHARS)
        return _fallback(facts)

    report = lexicon.check(text)
    if not report.ok:
        logger.warning("patient reply leaked (%s); using authored text",
                       ",".join(sorted(report.kinds)))
        reply = _fallback(facts)
        return Reply(reply.text, "template", reply.who, leaked=True,
                     leak_kinds=tuple(sorted(report.kinds)))

    return Reply(text, "model", "patient")
