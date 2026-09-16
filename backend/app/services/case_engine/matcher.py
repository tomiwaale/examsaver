"""
Deterministic matching of a spoken utterance to the case content it elicits.

This is the first and cheapest layer of the two-layer matching design: cues here,
the constrained classifier only for what falls through. It carries most of the
traffic, costs nothing, and — unlike a model — cannot invent a match.

THE ERROR BUDGET IS ASYMMETRIC, and everything here follows from it. A false
negative is recoverable: the student rephrases, asks again, and is credited. A
false positive is not: they are marked for a question they never asked and never
find out. So every threshold is set to under-match, and the classifier behind
this is the safety net for what it misses.

WHY FUZZY AT ALL. The session is voice. Deepgram is very good and still wrong
sometimes, especially on the words this product depends on — Nigerian English on
models trained largely on American English, plus eponyms and drug names. A mark
lost to a mis-transcription is the worst failure the feature has, so the matcher
tolerates transcription damage that a human reader would see straight through
("rovsing sign" for "Rovsing's sign") while refusing the loose, associative
matches that would cost precision.

FIVE TIERS, most certain first. The first tier to fire for a given cue wins, and
a cue that fires at a higher tier beats a longer cue firing at a lower one:

  exact      the utterance IS the cue                          1.00
  contains   the cue appears in it on token boundaries         0.95
  ordered    every cue token present, in order                 0.85
  unordered  every cue token present, any order                0.78
  fuzzy      every cue token present or near-present           0.66

0.66 sits deliberately just above `scoring.MIN_CONFIDENCE` (0.60): an ASR-damaged
match still earns the mark, because that is the whole point, while anything
weaker than a full-token match never reaches the scorer at all.
"""
from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Iterable

from .blueprint import iter_content, normalise, rubric_index

# Tier confidences. Read the module docstring before changing any of them.
CONF_EXACT = 1.0
CONF_CONTAINS = 0.95
CONF_ORDERED = 0.85
CONF_UNORDERED = 0.78
CONF_FUZZY = 0.66

# A spoken question elicits one or two facts. More than this and the match is
# almost certainly spurious — a long rambling turn sweeping a phase.
DEFAULT_LIMIT = 3

# A one-token cue is matched exactly or not at all. "onset" must not fuzzy-match
# "on set" or "unset"; the cost of being wrong outweighs the recall.
MIN_FUZZY_TOKEN_LEN = 6

# At most a third of a cue's tokens may be approximate, but ALWAYS at least one.
# Without the floor a two-token cue admits no damage at all (1/2 > 0.34), which
# rules out fuzzy matching for "rovsing sign" and "psoas sign" — precisely the
# eponyms it exists to recover. Each token still carries its own tight,
# length-scaled budget, so one approximate token is noise, not a free pass.
MAX_FUZZY_FRACTION = 0.34

# A fuzzy match needs at least one token we are certain about. Without an anchor
# a single damaged token decides the whole match, and "scrotum" would be earned
# by "scrotom" with nothing else corroborating it.
REQUIRE_EXACT_ANCHOR = True

# A cue carrying ONE content token is weak evidence however it matched, so it is
# capped at every tier except exact. Two ways a cue ends up here and both are
# traps: an authored one-word cue ("scrotum", which appears in the history
# question AND the examination request), and a longer cue that reduces to one
# token once filler is dropped — "are you on any medicine" is really just
# "medicine", and without the cap it beats "herbal medicine" on the utterance
# "any herbal medicine or agbo". The cap lets the more specific phrase win.
# Deliberately BELOW the scorer's credit threshold: an AMBIGUOUS one-token cue
# is a hint, never a mark.
#
# Token count alone is the wrong test, and blunting every one-token cue broke
# "FBC please", which is completely unambiguous. What matters is how
# DISTINCTIVE the token is, and the case itself answers that: a token appearing
# under exactly one content id is a name for that thing ("fbc", "agbo",
# "widal", "rovsing"); a token appearing under several is a word two different
# items happen to share ("medicine" belongs to both the drug history and the
# herbal question; "scrotum" to both the history question and the examination).
# Only the shared ones are capped, and the index is built at compile time.
MAX_SINGLE_TOKEN_CONFIDENCE = 0.55

# What a match must reach to be worth crediting. Mirrors scoring.MIN_CONFIDENCE
# — the two are asserted equal in the tests, because a drift between them would
# silently change what earns a mark.
CREDIT_THRESHOLD = 0.60

# Tokens too common to carry meaning on their own. Kept deliberately short: the
# cues are authored phrases, not free text, so aggressive stopping loses more
# than it gains.
# NOTE the possessive determiners are NOT here. "your", "my", "his" and "her"
# are the whole difference between a student ASKING ("your name please") and a
# student INTRODUCING THEMSELVES ("my name is doctor bola"). Dropping them as
# filler reduced "your name" to the bare token "name", which fired on both.
_FILLER = frozenset({
    "the", "a", "an", "of", "to", "is", "are", "was", "were", "do", "does",
    "did", "you", "him", "he", "she", "it", "i", "me",
    "and", "or", "for", "in", "on", "at", "any", "some", "so", "um",
    "uh", "er", "please", "can", "could", "would", "will", "let", "us",
    "okay", "ok", "now", "then", "just", "like", "well", "right",
})

# Collapse spelled-out abbreviations: "f b c" -> "fbc". The run may not START
# with "a" or "i", because those are English words and the article is what
# precedes an abbreviation almost every time it is spoken. Without the
# exclusion "a c t scan" collapses to "act scan" rather than "ct scan", and the
# CT penalty never fires — a student ordering an unnecessary scan is silently
# not marked down for it.
#
# The cost is that an abbreviation genuinely beginning with A or I ("a b g")
# collapses one letter short. Authors should list the joined form as a cue too;
# generous cue lists are the standing advice to reviewers anyway.
_SINGLE_LETTER_RUN = re.compile(r"\b(?:[b-hj-z]\s+)(?:[a-z]\s+){0,4}[a-z]\b")


def asr_key(text: str) -> str:
    """Normalise for matching, with the one transformation ASR forces on us.

    A spelled abbreviation comes back either as "f b c" or as "fbc" depending on
    the recogniser's mood, and a student says both. Runs of single letters are
    collapsed so the two forms meet: "f b c" and "fbc" are one key, and so are
    "d r e" and "dre".

    Built on `blueprint.normalise` rather than replacing it, so the cue index and
    the matcher cannot drift apart on punctuation or case.
    """
    base = normalise(text)
    if not base:
        return ""
    return _SINGLE_LETTER_RUN.sub(lambda m: m.group(0).replace(" ", ""), base)


def tokens(text: str) -> tuple[str, ...]:
    return tuple(t for t in asr_key(text).split() if t)


def content_tokens(text: str) -> tuple[str, ...]:
    """Tokens that carry meaning. Falls back to all tokens rather than returning
    nothing, so a cue made entirely of common words still matches exactly."""
    stripped = tuple(t for t in tokens(text) if t not in _FILLER)
    return stripped or tokens(text)


@dataclass(frozen=True)
class Match:
    content_id: str
    confidence: float
    tier: str
    cue: str
    phase: str | None = None
    # How many content tokens the cue asserted. Breaks ties between equally
    # confident matches in favour of the more specific claim — cue LENGTH would
    # get this backwards, since a long cue that reduces to one token is the
    # weakest evidence there is.
    specificity: int = 0

    def as_dict(self) -> dict:
        return {
            "content_id": self.content_id,
            "confidence": round(self.confidence, 3),
            "tier": self.tier,
            "cue": self.cue,
            "phase": self.phase,
            "specificity": self.specificity,
        }


@dataclass(frozen=True)
class _Cue:
    content_id: str
    raw: str
    key: str
    toks: tuple[str, ...]
    content: tuple[str, ...]
    phase: str | None
    # One content token, and that token is shared with another content item.
    # Set at compile time; see MAX_SINGLE_TOKEN_CONFIDENCE.
    ambiguous: bool = False


@dataclass(frozen=True)
class Matcher:
    """Compiled cue index for one immutable revision.

    Built once per `revision_id` and cached by the caller — revisions never
    change, so it never needs invalidating.
    """

    cues: tuple[_Cue, ...]

    def match(
        self,
        utterance: str,
        *,
        limit: int = DEFAULT_LIMIT,
        phases: Iterable[str] | None = None,
        min_confidence: float = CREDIT_THRESHOLD,
    ) -> list[Match]:
        """Content the utterance elicits, best first.

        Only matches at or above `min_confidence` are returned, so the default
        result is always safe to credit. Lower it to see the weak one-token
        hints — useful for seeding the classifier or for a "did you mean"
        prompt, never for scoring.

        `phases` narrows to the phases the session is actually in. Most of the
        matcher's plausible confusions are with content from a phase the student
        has not reached, so scoping is the cheapest precision there is — but it
        is optional, because a student may legitimately return to the history
        while examining.
        """
        key = asr_key(utterance)
        if not key:
            return []
        utt = tokens(utterance)
        utt_set = set(utt)
        wanted = set(phases) if phases is not None else None

        best: dict[str, Match] = {}
        for cue in self.cues:
            if wanted is not None and cue.phase is not None and cue.phase not in wanted:
                continue
            hit = self._score(cue, key, utt, utt_set)
            if hit is None or hit.confidence < min_confidence:
                continue
            current = best.get(cue.content_id)
            # Higher confidence wins; at equal confidence the longer cue does,
            # because it is the more specific claim.
            if (
                current is None
                or (hit.confidence, hit.specificity, len(hit.cue))
                > (current.confidence, current.specificity, len(current.cue))
            ):
                best[cue.content_id] = hit

        ranked = sorted(
            best.values(),
            key=lambda m: (-m.confidence, -m.specificity, -len(m.cue), m.content_id),
        )
        return ranked[:limit]

    def _score(
        self, cue: _Cue, key: str, utt: tuple[str, ...], utt_set: set[str]
    ) -> Match | None:
        weak = cue.ambiguous

        def made(conf: float, tier: str) -> Match:
            if weak and tier != "exact":
                conf = min(conf, MAX_SINGLE_TOKEN_CONFIDENCE)
                tier = tier + "_weak"
            return Match(cue.content_id, conf, tier, cue.raw, cue.phase,
                         specificity=len(cue.content))

        if not cue.key:
            return None

        if key == cue.key:
            return made(CONF_EXACT, "exact")

        if _contains_phrase(key, cue.key):
            return made(CONF_CONTAINS, "contains")

        needed = cue.content
        if not needed:
            return None

        if all(t in utt_set for t in needed):
            if _in_order(utt, needed):
                return made(CONF_ORDERED, "ordered")
            return made(CONF_UNORDERED, "unordered")

        matched = _fuzzy_cover(needed, utt)
        if matched is None:
            return None
        exact_count, fuzzy_count = matched
        total = exact_count + fuzzy_count
        if total == 0:
            return None
        if REQUIRE_EXACT_ANCHOR and exact_count == 0:
            return None
        if fuzzy_count > max(1, int(total * MAX_FUZZY_FRACTION)):
            return None
        return made(CONF_FUZZY, "fuzzy")


def compile_matcher(bp: dict) -> Matcher:
    """Compile every cue in a blueprint, longest first.

    Two passes. The first collects the cues; the second works out which
    single-token cues are ambiguous, which cannot be known until every cue in
    the case has been seen.

    Longest-first ordering matters for the first pass only: `match` keeps the
    best hit per content id, so ordering candidates by specificity resolves a
    tie between two cues for the same content without a second comparison.
    """
    rubric = rubric_index(bp)
    draft: list[dict] = []
    seen: set[tuple[str, str]] = set()

    for _path, entry in iter_content(bp):
        content_id = entry.get("id")
        if not isinstance(content_id, str) or not content_id:
            continue
        phase = rubric.phase_of(entry.get("rubric_id")) if entry.get("rubric_id") else None
        for raw in entry.get("cue") or []:
            if not isinstance(raw, str):
                continue
            key = asr_key(raw)
            if not key or (content_id, key) in seen:
                continue
            seen.add((content_id, key))
            draft.append({
                "content_id": content_id, "raw": raw, "key": key,
                "toks": tokens(raw), "content": content_tokens(raw), "phase": phase,
            })

    # Which content items lay claim to each token.
    owners: dict[str, set[str]] = {}
    for d in draft:
        for token in d["content"]:
            owners.setdefault(token, set()).add(d["content_id"])

    compiled = [
        _Cue(
            content_id=d["content_id"], raw=d["raw"], key=d["key"],
            toks=d["toks"], content=d["content"], phase=d["phase"],
            ambiguous=len(d["content"]) <= 1
                      and len(owners.get(d["content"][0], ())) > 1
                      if d["content"] else True,
        )
        for d in draft
    ]
    compiled.sort(key=lambda c: (-len(c.key), c.content_id))
    return Matcher(cues=tuple(compiled))


# ── Token mechanics ───────────────────────────────────────────────────────────


def _contains_phrase(haystack: str, needle: str) -> bool:
    """Substring, but only on token boundaries.

    Without the boundary check "any" matches "company" and every cue containing
    a short word fires on half the transcript.
    """
    idx = haystack.find(needle)
    while idx != -1:
        before_ok = idx == 0 or haystack[idx - 1] == " "
        end = idx + len(needle)
        after_ok = end == len(haystack) or haystack[end] == " "
        if before_ok and after_ok:
            return True
        idx = haystack.find(needle, idx + 1)
    return False


def _in_order(utt: tuple[str, ...], needed: tuple[str, ...]) -> bool:
    """Are the cue's tokens a subsequence of the utterance's?"""
    it = iter(utt)
    return all(token in it for token in needed)


def _fuzzy_cover(
    needed: tuple[str, ...], utt: tuple[str, ...]
) -> tuple[int, int] | None:
    """Cover every cue token with an utterance token, exactly or nearly.

    Returns (exact, fuzzy) counts, or None if any token could not be covered at
    all. Every token must be accounted for: a cue is a phrase, and half a phrase
    is not evidence that the phrase was spoken.
    """
    remaining = list(utt)
    exact = fuzzy = 0

    for token in needed:
        if token in remaining:
            remaining.remove(token)
            exact += 1
            continue
        if len(token) < MIN_FUZZY_TOKEN_LEN:
            return None
        near = _closest(token, remaining)
        if near is None:
            return None
        remaining.remove(near)
        fuzzy += 1

    return exact, fuzzy


def _closest(token: str, candidates: list[str]) -> str | None:
    budget = _budget(token)
    for candidate in candidates:
        if abs(len(candidate) - len(token)) > budget:
            continue
        if _within(token, candidate, budget):
            return candidate
    return None


def _budget(token: str) -> int:
    """How much transcription damage a token may carry.

    Scaled by length, because an edit in a short word usually makes it a
    different word, while an edit in a long one is almost always noise.
    """
    if len(token) >= 10:
        return 2
    if len(token) >= MIN_FUZZY_TOKEN_LEN:
        return 1
    return 0


def _within(a: str, b: str, budget: int) -> bool:
    """Levenshtein distance, abandoned as soon as it exceeds `budget`."""
    if a == b:
        return True
    if budget <= 0:
        return False
    if abs(len(a) - len(b)) > budget:
        return False

    previous = list(range(len(b) + 1))
    for i, ca in enumerate(a, start=1):
        current = [i]
        for j, cb in enumerate(b, start=1):
            current.append(
                min(
                    previous[j] + 1,
                    current[j - 1] + 1,
                    previous[j - 1] + (ca != cb),
                )
            )
        if min(current) > budget:
            return False
        previous = current
    return previous[-1] <= budget
