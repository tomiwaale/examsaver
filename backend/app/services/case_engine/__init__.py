"""
Clinical case scenarios — virtual patient clerking and consultant viva.

A case is a structured, doctor-reviewed *blueprint*. The model is only a
role-play renderer over it and never authors a clinical fact at runtime. The
modules here are split along that line:

  blueprint.py  — the schema, its validator, and the derived indexes every
                  other module reads. No model calls.
  lexicon.py    — the leak check: does a generated turn assert anything that
                  was not in the permitted fact universe for that turn.
  matcher.py    — deterministic cue matching, which handles most turns.
  classifier.py — the constrained fallback when cue matching misses.
  patient.py    — renders a patient reply from permitted facts.
  findings.py   — examination and investigation lookup. No model calls.
  consultant.py — the viva.
  judge.py      — binary accept/reject against doctor-authored phrasings.
  scoring.py    — all the arithmetic. No model calls.

Leaf modules take `chat` as an injected parameter rather than importing
`generator`, which is how `ai_generator/quality.py` avoids the circular
dependency between the two.
"""
