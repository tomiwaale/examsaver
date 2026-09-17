"""
Moving between sections of the proforma.

A student who has finished bio-data says so and moves on. Until now nothing
could: the session opened in `biodata` and stayed there for the whole clerking,
because `advanced_to` was declared on TurnOutcome and never once set.

The phase is a POSITION, not a gate. Matching is not phase-scoped, so a history
question remembered during the examination still matches and still earns its
mark — which is how clerking actually goes. What the phase drives is the rail,
the lexicon the renderer is primed with, and the section each turn is filed
under.

Intent is matched deterministically, never by a model. Two reasons. A model
asked "was that a command?" will sometimes say yes to a clinical question, and
the cost of being wrong is silently skipping a section the student was still
working through. And a model call here would sit on the hot path of every
single turn, for a decision that is a table lookup.

The patterns are anchored at the start of the utterance, which is what keeps
"does the pain move to your back" from reading as "move to". Nothing here
matches a bare "go on" either: said to a patient that means keep talking.
"""
from __future__ import annotations

import re
from typing import Optional

from .matcher import asr_key

# The sections a student walks, in order. `presentation`, `viva` and `report`
# are not here: they are separate screens reached by presenting, not by asking.
CLERKING_PHASES: tuple[str, ...] = (
    "biodata",
    "presenting_complaint",
    "hpc",
    "systemic_review",
    "past_history",
    "drug_history",
    "family_history",
    "social_history",
    "summary",
    "examination",
    "differential",
    "investigations",
    "management",
)

# Returned when the student said "move on" without naming where to.
NEXT = "__next__"

LABELS: dict[str, str] = {
    "biodata": "Bio-data",
    "presenting_complaint": "Presenting complaint",
    "hpc": "History of presenting complaint",
    "systemic_review": "Systemic review",
    "past_history": "Past history",
    "drug_history": "Drug history",
    "family_history": "Family history",
    "social_history": "Social history",
    "summary": "Summary",
    "examination": "Examination",
    "differential": "Differential",
    "investigations": "Investigations",
    "management": "Management",
}

# What a student actually calls each section, out loud, including the forms a
# recogniser produces: "bio data" for biodata, "h p c" collapsed to "hpc" by
# asr_key, "pmh" for past medical history.
_SYNONYMS: dict[str, str] = {
    "bio data": "biodata", "biodata": "biodata", "demographics": "biodata",
    "biographical data": "biodata", "personal details": "biodata",

    "presenting complaint": "presenting_complaint",
    "presenting complaints": "presenting_complaint",
    "chief complaint": "presenting_complaint",
    "complaint": "presenting_complaint",
    "pc": "presenting_complaint",

    "history of presenting complaint": "hpc",
    "history of the presenting complaint": "hpc",
    "history of presenting illness": "hpc",
    "history of complaint": "hpc",
    "hpc": "hpc", "hpi": "hpc",

    "systemic review": "systemic_review", "systems review": "systemic_review",
    "review of systems": "systemic_review", "systemic enquiry": "systemic_review",
    "ros": "systemic_review",

    "past history": "past_history", "past medical history": "past_history",
    "medical history": "past_history", "pmh": "past_history",

    "drug history": "drug_history", "medication history": "drug_history",
    "medications": "drug_history", "drugs": "drug_history", "dh": "drug_history",

    "family history": "family_history", "fh": "family_history",

    "social history": "social_history", "sh": "social_history",

    "summary": "summary", "summarise": "summary", "summarize": "summary",

    "examination": "examination", "exam": "examination",
    "physical examination": "examination", "examine": "examination",

    "differential": "differential", "differentials": "differential",
    "differential diagnosis": "differential",
    "differential diagnoses": "differential",

    "investigations": "investigations", "investigation": "investigations",
    "tests": "investigations", "ix": "investigations",

    "management": "management", "treatment": "management", "plan": "management",
    "management plan": "management",
}

# Said on its own, these mean "the next section" and nothing else.
_NEXT_PHRASES = frozenset({
    "next", "next section", "next part", "move on", "moving on",
    "lets move on", "let us move on", "we can move on", "shall we move on",
    "can we move on", "move on please", "lets move forward", "move forward",
    "next one", "on to the next", "on to the next section",
})

# Politeness and hesitation carry no instruction; stripped so "okay doctor,
# let's move on" is the same utterance as "move on".
_TRIM = frozenset({
    "ok", "okay", "alright", "all right", "right", "so", "well", "now",
    "please", "thanks", "thank", "you", "doctor", "doc", "um", "erm", "uh",
    "er", "hmm", "yeah", "yes", "and", "then",
})

_MOVE_TO = re.compile(
    r"^(?:lets|let us|we can|can we|could we|shall we|i want to|i would like to|"
    r"id like to|i will|ill|im going to|i am going to)?\s*"
    r"(?:move|go|proceed|continue|jump|switch|turn)\s*"
    r"(?:on|over|ahead|straight)?\s*(?:to|into|onto)\s+(?:the\s+)?(.+)$"
)

_DONE_WITH = re.compile(
    r"^(?:i am|im|i'm|we are|were|that is|thats|that's)?\s*"
    r"(?:done|finished|through|good|okay|ok)\s*"
    r"(?:with|asking|taking|for)\s+(?:the\s+)?(.+)$"
)

_THATS_ALL = re.compile(
    r"^(?:that is|thats|that's|this is)?\s*all\s*(?:for|about|on)\s+(?:the\s+)?(.+)$"
)


# `asr_key` drops the apostrophe and leaves the tail as its own token, so
# "that's" arrives as "that s" and "I'm" as "i m". It does not rejoin them
# because its own single-letter rule deliberately exempts "a" and "i", which are
# words. Intent matching needs the contracted spelling back, and only intent
# matching does — cue matching is untouched by this.
_CONTRACTION = re.compile(r"\b([a-z]{1,6}) (s|m|re|ve|ll|t|d)\b")


def _trimmed(utterance: str) -> str:
    """Normalise, rejoin contractions, then drop leading and trailing filler."""
    key = _CONTRACTION.sub(lambda m: m.group(1) + m.group(2), asr_key(utterance))
    words = [w for w in key.split() if w]
    while words and words[0] in _TRIM:
        words.pop(0)
    while words and words[-1] in _TRIM:
        words.pop()
    return " ".join(words)


def _phase_named(text: str) -> Optional[str]:
    """Resolve a spoken section name, tolerating a trailing 'section'/'now'."""
    key = text.strip()
    for suffix in (" section", " part", " now", " next", " bit"):
        if key.endswith(suffix):
            key = key[: -len(suffix)].strip()
    return _SYNONYMS.get(key)


def advance_intent(utterance: str) -> Optional[str]:
    """A phase id to jump to, `NEXT` for the following section, or None.

    None is the common answer and the safe one: anything that is not plainly an
    instruction is a question for the patient.
    """
    key = _trimmed(utterance)
    if not key:
        return None

    if key in _NEXT_PHRASES:
        return NEXT

    m = _MOVE_TO.match(key)
    if m:
        target = m.group(1).strip()
        if target in ("next", "next section", "next part", "next one"):
            return NEXT
        return _phase_named(target)

    for pattern in (_DONE_WITH, _THATS_ALL):
        m = pattern.match(key)
        if m:
            # "done with the drug history" means leave the drug history, not
            # enter it. Naming a section that is not the current one is still a
            # request to move on, and the caller knows which phase that is.
            named = _phase_named(m.group(1).strip())
            return _after(named) if named else NEXT

    return None


def _after(phase: str) -> str:
    nxt = next_phase(phase)
    return nxt or NEXT


def next_phase(phase: str) -> Optional[str]:
    """The section after this one, or None at the end of the clerking."""
    try:
        i = CLERKING_PHASES.index(phase)
    except ValueError:
        return None
    return CLERKING_PHASES[i + 1] if i + 1 < len(CLERKING_PHASES) else None


def resolve(utterance: str, current_phase: str) -> Optional[str]:
    """What phase this utterance asks for, given where the student is now.

    Returns None when the utterance is not an instruction, and None when it
    asks for the section already open — re-entering it would file a system turn
    saying nothing happened.
    """
    intent = advance_intent(utterance)
    if intent is None:
        return None
    target = next_phase(current_phase) if intent is NEXT or intent == NEXT else intent
    if not target or target == current_phase:
        return None
    return target


def moved_line(target: str) -> str:
    """What the rail says when the section changes. No mark, no progress."""
    return LABELS.get(target, target.replace("_", " ").capitalize())


END_OF_CLERKING_LINE = (
    "That is the end of the clerking. Present the case when you are ready."
)
