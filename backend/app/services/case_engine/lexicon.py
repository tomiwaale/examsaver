"""
The leak check: does a generated patient turn assert anything the case does not?

This is the enforcement half of the central constraint. The prompt ASKS the
model to speak only from the blueprint; `quality.py` established the house
position that a prompt is advisory and code is not, and this is that code.

WHAT COUNTS AS A LEAK. Not "a word the blueprint does not contain" — paraphrase
is the entire job, and a patient who could only echo authored strings would not
be a patient. What is checked is the assertion of CLINICAL FACT the case cannot
support, in three kinds, ordered by how much damage they do and how certainly
they can be caught:

  dose        a dose-shaped token not traceable to the reviewed blueprint. The
              highest-consequence failure this product has, and the most
              mechanically detectable. Always fatal.
  number      any figure the permitted facts do not contain. "I vomited five
              times" when the case says twice; a temperature, a duration, an
              age. Numbers are where a patient's story is actually falsified,
              and they are exact, so this is cheap and near-zero false positive.
  diagnosis   a word naming what is wrong with the patient. Absolute, and
              checked before anything else: "it is appendicitis" is ONE novel
              word, so the tolerant vocabulary rule below waves it through while
              it is simultaneously the worst thing the patient could possibly
              say. Volume is the wrong test for this one — identity is.
  vocabulary  other content words drawn from nowhere in the case. Softer, and
              deliberately tolerant: a handful of novel ordinary words is
              paraphrase, a pile of novel clinical ones is invention.

NEVER RETRY A LEAK. A retry is another sample from the same distribution and
another chance to leak, at twice the cost. The caller falls back to the
blueprint's own `patient_says` and records `render_source='template'`. That
fallback is why `patient_says` is a required field: there must always be
something safe to say.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field

from .blueprint import extract_doses, fact_universe, normalise, section_for_phase

# Below this length a novel word is almost always ordinary English rather than a
# clinical term. Medical vocabulary is long: "haematemesis", "peritonitis",
# "rigidity", "guarding", "tenderness".
MIN_SUSPICIOUS_LEN = 7

# How many novel content words a reply may carry before it stops looking like
# paraphrase. Two is generous on purpose — this layer exists to catch invention,
# not to police register, and the numeric rules above it do the precise work.
MAX_NOVEL_WORDS = 2

# Diagnosis words shorter than this are too likely to be ordinary English to
# blacklist outright ("acute", "colic").
MIN_DIAGNOSIS_LEN = 6

_NUMBER = re.compile(r"\b\d+(?:\.\d+)?\b")
_WORD = re.compile(r"[a-z][a-z'’-]*")

# Number words, because a patient says "twice" and "a couple of days", and a
# model asked to paraphrase "2" will write "two". Mapped to digits so the
# permitted-number check sees through the spelling.
_NUMBER_WORDS = {
    "zero": "0", "one": "1", "once": "1", "two": "2", "twice": "2",
    "three": "3", "thrice": "3", "four": "4", "five": "5", "six": "6",
    "seven": "7", "eight": "8", "nine": "9", "ten": "10", "eleven": "11",
    "twelve": "12", "twenty": "20", "thirty": "30", "forty": "40",
    "fifty": "50", "sixty": "60", "hundred": "100",
}

# Ordinary speech a patient may reach for that no case would bother to author.
# Deliberately conversational rather than medical: a clinical term arriving from
# outside the case is exactly what must NOT be waved through.
_COMMON = frozenset("""
about actually afraid after again against already alright although always
another answer anybody anymore anything anyway around because become been
before behind believe better between beyond called cannot certain change
coming complete could couldn count course different difficult doctor doing
during each either enough especially even ever every everything exactly
except feeling finish first followed forget forward found friend further
getting given giving going happen happened having hearing herself himself
hospital however hundred imagine important inside instead itself just keeping
kind knowing later least leave little living longer looking making manage
maybe mean might morning mostly moving much myself nearly needed neither
never nobody nothing notice number often only other others ourselves outside
particular people perhaps person please probably problem properly question
quite rather really reason remember same saying school second seeing seem
seems sense several should showing similar simple since small some somebody
somehow someone something sometimes somewhere sorry started still stopped
strange suppose sure surely taking talking tell terrible thank their them
themselves there therefore thing think thought through together told tomorrow
tonight towards trouble trying under understand until usually very want
wanted watch weeks well were what whatever when whenever where whether which
while whole will wish with within without wonder worry worse would write
year years yesterday yet yourself
""".split())


@dataclass(frozen=True)
class Leak:
    kind: str          # 'dose' | 'number' | 'vocabulary'
    token: str
    detail: str

    def as_dict(self) -> dict[str, str]:
        return {"kind": self.kind, "token": self.token, "detail": self.detail}


@dataclass(frozen=True)
class LeakReport:
    ok: bool
    leaks: tuple[Leak, ...] = ()

    @property
    def kinds(self) -> set[str]:
        return {leak.kind for leak in self.leaks}

    def as_dict(self) -> dict:
        return {"ok": self.ok, "leaks": [leak.as_dict() for leak in self.leaks]}


@dataclass(frozen=True)
class Lexicon:
    """What one turn, in one phase, is permitted to say.

    Built per (revision, phase) and cheap to keep: a revision is immutable, so
    the caller caches these next to the compiled matcher.
    """

    phase: str
    vocabulary: frozenset[str] = frozenset()
    numbers: frozenset[str] = frozenset()
    doses: frozenset[str] = frozenset()
    # Words that name the answer. A blacklist rather than an absence, because
    # one of them is enough.
    forbidden: frozenset[str] = frozenset()

    def check(self, text: str) -> LeakReport:
        return find_leaks(text, self)


def build_lexicon(bp: dict, phase: str) -> Lexicon:
    """Derive the permitted universe for a phase.

    Numbers come from the PHASE only — a temperature that belongs to the
    examination has no business in a history answer, and tightness here costs
    nothing because numbers are exact.

    Vocabulary is drawn from the WHOLE case. The patient's register is
    consistent across phases, and scoping words per phase produced false
    positives on ordinary paraphrase without catching anything the numeric rules
    did not already have.
    """
    phase_facts = fact_universe(bp, phase)

    numbers: set[str] = set()
    for text in phase_facts:
        numbers.update(_numbers_in(text))

    vocabulary: set[str] = set(_COMMON)
    for text in _all_spoken(bp):
        vocabulary.update(_words_in(text))

    doses = {normalise(d) for d in extract_doses(bp)}

    # The diagnosis and the differentials, reduced to the distinctive words that
    # name them and are not already something the patient legitimately says.
    # "testicular" survives as ordinary vocabulary because the scrotal
    # examination is authored; "torsion" and "appendicitis" do not.
    truth = bp.get("truth") or {}
    candidates: list[str] = []
    if isinstance(truth.get("diagnosis"), str):
        candidates += _words_in(truth["diagnosis"])
    for differential in truth.get("differentials_correct") or []:
        if isinstance(differential, str):
            candidates += _words_in(differential)
    forbidden = {
        word for word in candidates
        if len(word) >= MIN_DIAGNOSIS_LEN and word not in vocabulary
    }

    return Lexicon(
        phase=phase,
        vocabulary=frozenset(vocabulary),
        numbers=frozenset(numbers),
        doses=frozenset(doses),
        forbidden=frozenset(forbidden),
    )


def find_leaks(text: str, lexicon: Lexicon) -> LeakReport:
    """Check one generated turn. Pure, fast, and never raises."""
    if not isinstance(text, str) or not text.strip():
        return LeakReport(ok=True)

    leaks: list[Leak] = []

    # Numbers that belong to a PERMITTED dose are exempt from the number rule
    # below. Without this, quoting a dose the case does contain — "they said
    # 500 mg" — leaks as an out-of-phase figure, and the two rules fight.
    exempt: set[str] = set()

    for token in _dose_tokens(text):
        if normalise(token) in lexicon.doses:
            exempt.update(_NUMBER.findall(token))
        else:
            leaks.append(Leak(
                "dose", token,
                "A drug dose the reviewed case does not contain.",
            ))

    for token in _numbers_in(text) - exempt:
        if token not in lexicon.numbers:
            leaks.append(Leak(
                "number", token,
                f"No fact in the '{lexicon.phase}' phase carries this figure.",
            ))

    words = _words_in(text)

    # Checked on identity, not on volume: one is enough.
    for word in words:
        if word in lexicon.forbidden:
            leaks.append(Leak(
                "diagnosis", word,
                "Names the diagnosis or a differential. The patient does not "
                "know what is wrong with them, and saying so ends the case.",
            ))

    novel = [
        word for word in words
        if len(word) >= MIN_SUSPICIOUS_LEN and word not in lexicon.vocabulary
    ]
    if len(novel) > MAX_NOVEL_WORDS:
        leaks.append(Leak(
            "vocabulary", ", ".join(sorted(set(novel))[:6]),
            f"{len(novel)} content words appear nowhere in the case.",
        ))

    return LeakReport(ok=not leaks, leaks=tuple(leaks))


# ── Extraction ────────────────────────────────────────────────────────────────


# Tens that combine with a following unit: "twenty two" is 22, not 20 and 2.
_TENS = {"twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
         "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90}
_UNITS = {"one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
          "six": 6, "seven": 7, "eight": 8, "nine": 9}


def _numbers_in(text: str) -> set[str]:
    """Digits, plus spelled-out numbers mapped to digits.

    A model paraphrasing "2" will write "two", and a case authored as "twice"
    must not make "2" a leak. Both sides resolve to a value rather than a
    spelling.

    Compounds are joined and the PARTS DISCARDED: "twenty two" is 22. Emitting
    20 and 2 as well would leak a patient's age — the case says "22", neither
    part matches, and a perfectly faithful answer is rejected.
    """
    lowered = text.lower()
    found = set(_NUMBER.findall(lowered))

    words = _WORD.findall(lowered)
    index = 0
    while index < len(words):
        word = words[index]
        tens = _TENS.get(word)
        if tens is not None and index + 1 < len(words) and words[index + 1] in _UNITS:
            found.add(str(tens + _UNITS[words[index + 1]]))
            index += 2
            continue
        mapped = _NUMBER_WORDS.get(word)
        if mapped:
            found.add(mapped)
        index += 1

    return found


def _words_in(text: str) -> list[str]:
    return [w.replace("’", "'") for w in _WORD.findall(text.lower())]


def _dose_tokens(text: str) -> list[str]:
    return extract_doses({"t": text})


def _all_spoken(bp: dict) -> list[str]:
    """Only what is actually SAID OUT LOUD during a session.

    Excluding `truth` is not enough, and assuming it was is how the first
    version of this module let a patient announce their own diagnosis. The viva
    model answers, the management plan, the rubric labels and an investigation's
    interpretation ALL name the condition — build the vocabulary from the whole
    document and "appendicitis" becomes a permitted word.

    So this walks the voiced surfaces explicitly, and nothing else: what the
    patient says, how they speak, and the findings and results an examiner reads
    back. Anything a student hears, and not one word more.
    """
    bp = bp or {}
    out: list[str] = []

    patient = bp.get("patient") or {}
    _collect(patient.get("persona"), out)
    for entry in (patient.get("biodata") or {}).values():
        if isinstance(entry, dict):
            _collect(entry.get("patient_says"), out)

    for entries in (bp.get("history") or {}).values():
        for entry in entries if isinstance(entries, list) else []:
            if isinstance(entry, dict):
                _collect(entry.get("patient_says"), out)

    exam = bp.get("examination") or {}
    groups = [exam.get("general") or []] + list((exam.get("systems") or {}).values())
    for group in groups:
        for entry in group if isinstance(group, list) else []:
            if isinstance(entry, dict):
                _collect(entry.get("finding"), out)
                _collect(entry.get("label"), out)

    for entry in bp.get("investigations") or []:
        if isinstance(entry, dict):
            # `result` is read back to the student; `interpretation` is debrief
            # only and names the diagnosis.
            _collect(entry.get("result"), out)
            _collect(entry.get("label"), out)

    return out


def _collect(node, out: list[str]) -> None:
    if isinstance(node, dict):
        for key, value in node.items():
            if key in ("id", "rubric_id", "slug"):
                continue
            _collect(value, out)
    elif isinstance(node, list):
        for value in node:
            _collect(value, out)
    elif isinstance(node, str) and node.strip():
        out.append(node)
