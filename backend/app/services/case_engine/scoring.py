"""
Deterministic scoring for a clinical case session.

The model never assigns a number. It contributes exactly two things, both
constrained: a set of rubric ids it believes an utterance matched (a closed
enum, each carrying an evidence span verified before it counts), and
accept/reject verdicts against phrasings a doctor wrote. Every weight, every
cap, every percentage happens here.

WHY THERE IS NO GLOBAL COVERAGE/JUDGE SPLIT
-------------------------------------------
The obvious design fixes the two channels at, say, 75/25. It is wrong, and the
way it fails is silent: four phases of this case — summary, differential
diagnosis, management and viva — contain only judged items, and together they
carry 26% of the mark. Under a fixed 25% judge channel the coverage channel can
contribute at most 74%, so a student who clerks perfectly tops out near 80% and
the remaining marks are unreachable by anyone. Nobody would notice for months.

So a phase is scored on what that phase contains: its coverage items and its
judged items share one denominator, and the phase's own weight is the only thing
that decides how much it is worth. The judge's share of the whole mark is then a
DERIVED property of the blueprint, not a constant here — and `judge_share()`
reports it so `validate_blueprint` can refuse a case that leans on free-text
judgement more than `MAX_JUDGE_SHARE`. A blueprint that puts half its marks on
prose is an authoring problem, and pushing it to authoring time is better than
having the scorer quietly reweight what a doctor signed off.

THE FLOORS
----------
A scorer that can be wrong in both directions is worse than one that is only
ever generous:

  MAX_PENALTY_FRACTION        negative marking can never remove more than a
                              fifth of what was earned. Three wasteful
                              investigations are a lesson, not a fail.
  MAX_JUDGE_REJECT_FRACTION   the judge cannot reject more than 40% of the items
                              it rules on — the same floor, for the same reason,
                              as MAX_REVIEW_REJECT_FRACTION in quality.py.
  MIN_CONFIDENCE              a match the classifier is unsure of is not a
                              match. Applied here as well as in the classifier,
                              so the rule is testable without a model.

And one stance rather than a floor, taken from `apply_verdicts` in quality.py:
an item nobody ruled on is not a rejection. Classifier silence costs nothing;
judge silence is an accept.

Critical misses CAP THE OUTCOME, they do not subtract. A student who never
examined the scrotum of a young man with right iliac fossa pain has not earned a
distinction for a tidy history — but the number is the wrong place to say so.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Iterable

from .blueprint import (
    EARNING_KINDS,
    MAX_JUDGE_SHARE,
    PENALTY_KINDS,
    Rubric,
    rubric_index,
)

# Bumped when the arithmetic changes, and stored on every score row so an old
# report can still say which rules produced it.
SCORING_VERSION = 1

MIN_CONFIDENCE = 0.60
MAX_PENALTY_FRACTION = 0.20
MAX_JUDGE_REJECT_FRACTION = 0.40

# MAX_JUDGE_SHARE lives in `blueprint` — it is a property of a valid case, not
# of the arithmetic, and rule V47 enforces it at authoring time. Re-exported
# here because callers reach for it alongside `judge_share`.

PASS_MARK = 0.50
DISTINCTION_MARK = 0.75


@dataclass
class PhaseResult:
    phase: str
    weight: float
    earned: float
    available: float
    percent: float
    matched: list[str] = field(default_factory=list)
    missed: list[str] = field(default_factory=list)

    def as_dict(self) -> dict[str, Any]:
        return {
            "phase": self.phase,
            "weight": round(self.weight, 4),
            "earned": round(self.earned, 2),
            "available": round(self.available, 2),
            "percent": round(self.percent * 100, 1),
            "matched": self.matched,
            "missed": self.missed,
        }


@dataclass
class ScoreCard:
    scoring_version: int
    raw_score: float
    penalty_total: float
    final_score: float
    max_score: float
    percent: float
    outcome: str
    judge_share: float
    critical_misses: list[str]
    per_phase: dict[str, PhaseResult]
    matched_items: list[str]
    missed_items: list[str]
    penalty_items: list[dict]
    judge_verdicts: list[dict]

    def as_dict(self) -> dict[str, Any]:
        return {
            "scoring_version": self.scoring_version,
            "raw_score": self.raw_score,
            "penalty_total": self.penalty_total,
            "final_score": self.final_score,
            "max_score": self.max_score,
            "percent": self.percent,
            "outcome": self.outcome,
            "judge_share": round(self.judge_share, 4),
            "critical_misses": self.critical_misses,
            "per_phase": {k: v.as_dict() for k, v in self.per_phase.items()},
            "matched_items": self.matched_items,
            "missed_items": self.missed_items,
            "penalty_items": self.penalty_items,
            "judge_verdicts": self.judge_verdicts,
        }


# ── Blueprint-level properties ────────────────────────────────────────────────


def judge_share(rubric: Rubric) -> float:
    """What fraction of the whole mark rests on free-text judgement.

    Derived from the blueprint, never assumed. `validate_blueprint` refuses a
    case above `MAX_JUDGE_SHARE`; the scorer reports it on every score row so a
    drifting library is visible without re-deriving it.
    """
    total = 0.0
    for phase, weight in rubric.phase_weights.items():
        cov, judged = _phase_available(rubric, phase)
        denom = cov + judged
        if denom > 0:
            total += (judged / denom) * weight
    return total


def _phase_available(rubric: Rubric, phase: str) -> tuple[float, float]:
    """(coverage available, judged available) for one phase.

    Bonus items are excluded from the coverage denominator: they earn, but a
    student who does everything expected should reach 100% of the phase without
    them. Including them would make the expected path unreachable.
    """
    cov = 0.0
    judged = 0.0
    for item in rubric.by_phase(phase):
        kind = item.get("kind")
        if kind in EARNING_KINDS and kind != "bonus":
            cov += _w(item.get("weight"))
        elif kind == "judged":
            judged += _w(item.get("weight"))
    return cov, judged


# ── Scoring ───────────────────────────────────────────────────────────────────


def score_session(
    blueprint: dict,
    matched_rubric: dict[str, dict] | None = None,
    penalties_triggered: Iterable[dict] | None = None,
    judge_verdicts: Iterable[dict] | None = None,
    submissions: Iterable[str] | None = None,
) -> ScoreCard:
    """Score one session.

    `submissions` names the judged items the student actually produced content
    for — the summary they gave, the differential they offered, the management
    plan they wrote. It matters because "judge silence is an accept" is a rule
    about a judge that was ASKED and did not answer, not about a student who
    never wrote anything. Without it a student who does nothing at all collects
    every judged item for free. Items carrying a verdict are treated as
    submitted, so a caller that has verdicts need not pass this separately.
    """
    rubric = rubric_index(blueprint)
    matched_rubric = matched_rubric or {}
    penalties_triggered = list(penalties_triggered or [])
    judge_verdicts = list(judge_verdicts or [])

    credited = _credited_ids(rubric, matched_rubric)
    accepted, applied_verdicts = _apply_judge(rubric, judge_verdicts, submissions)

    per_phase: dict[str, PhaseResult] = {}
    composite = 0.0

    for phase, weight in rubric.phase_weights.items():
        result = _score_phase(rubric, phase, weight, credited, accepted)
        per_phase[phase] = result
        composite += result.percent * weight

    max_score = rubric.max_score
    raw_score = composite * max_score

    penalty_total, penalty_items = _score_penalties(
        rubric, penalties_triggered, raw_score, max_score
    )

    final_score = max(0.0, raw_score - penalty_total)
    percent = (final_score / max_score) if max_score else 0.0

    critical_misses = [
        cid for cid in rubric.critical_items
        if cid not in credited and cid not in accepted
    ]

    outcome = _outcome(percent, critical_misses)

    return ScoreCard(
        scoring_version=SCORING_VERSION,
        raw_score=round(raw_score, 2),
        penalty_total=round(penalty_total, 2),
        final_score=round(final_score, 2),
        max_score=round(max_score, 2),
        percent=round(percent * 100, 2),
        outcome=outcome,
        judge_share=judge_share(rubric),
        critical_misses=critical_misses,
        per_phase=per_phase,
        matched_items=sorted(credited),
        missed_items=_all_missed(rubric, credited, accepted),
        penalty_items=penalty_items,
        judge_verdicts=applied_verdicts,
    )


def _credited_ids(rubric: Rubric, matched: dict[str, dict]) -> set[str]:
    """Only confident matches against real rubric ids count.

    The classifier already applied its own threshold; this is the second gate,
    here rather than there so the rule is visible in the scorer and testable
    without a model.
    """
    out: set[str] = set()
    for item_id, match in matched.items():
        if rubric.get(item_id) is None:
            continue
        confidence = _w(match.get("confidence"), default=1.0) if isinstance(match, dict) else 1.0
        if confidence >= MIN_CONFIDENCE:
            out.add(item_id)
    return out


def _apply_judge(
    rubric: Rubric,
    verdicts: list[dict],
    submissions: Iterable[str] | None = None,
) -> tuple[set[str], list[dict]]:
    """Resolve accept/reject per judged item, with the harshness floor.

    Three states, not two:

      not submitted   the student never produced this — no credit. Silence from
                      a judge that was never asked is not an accept, and
                      treating it as one hands a student who did nothing the
                      whole judged share of the mark.
      submitted, no verdict   ACCEPTED. This is the real "silence is not a
                      rejection" case, as `apply_verdicts` has it in quality.py.
      submitted, rejected     rejected, unless the harshness floor reverses it.

    When the judge wants to reject more than it is allowed to, the LEAST
    confident rejections are converted back to accepts — the mirror image of
    `apply_verdicts` keeping the highest scorers when a critic over-rejects.
    """
    judged_items = rubric.judged
    if not judged_items:
        return set(), []

    by_id: dict[str, dict] = {}
    for verdict in verdicts:
        if isinstance(verdict, dict) and rubric.kind(verdict.get("item_id")) == "judged":
            by_id[verdict["item_id"]] = verdict

    # A verdict is itself evidence the student submitted something to judge.
    eligible = {s for s in (submissions or ()) if rubric.kind(s) == "judged"}
    eligible |= set(by_id)

    rejections = sorted(
        (v for v in by_id.values() if v.get("accepted") is False),
        key=lambda v: (_w(v.get("confidence")), v.get("item_id", "")),
    )
    # The floor is a fraction of what was actually ruled on, not of every judged
    # item in the case — otherwise a case where only one item was submitted can
    # never have that item rejected.
    max_rejections = int(len(eligible) * MAX_JUDGE_REJECT_FRACTION)
    upheld = (
        {v["item_id"] for v in rejections[len(rejections) - max_rejections:]}
        if len(rejections) > max_rejections
        else {v["item_id"] for v in rejections}
    )

    accepted: set[str] = set()
    applied: list[dict] = []
    for item in sorted(judged_items, key=lambda i: i.get("id", "")):
        item_id = item["id"]
        verdict = by_id.get(item_id)
        submitted = item_id in eligible
        is_accepted = submitted and item_id not in upheld
        if is_accepted:
            accepted.add(item_id)
        applied.append({
            "item_id": item_id,
            "label": item.get("label"),
            "accepted": is_accepted,
            "submitted": submitted,
            "judge_said": None if verdict is None else verdict.get("accepted"),
            "floored": verdict is not None
                       and verdict.get("accepted") is False
                       and is_accepted,
            "reason": (
                None if verdict is None or is_accepted
                else verdict.get("reason")
            ) if submitted else "Nothing was submitted for this.",
        })
    return accepted, applied


def _score_phase(
    rubric: Rubric,
    phase: str,
    weight: float,
    credited: set[str],
    accepted: set[str],
) -> PhaseResult:
    """One phase, scored on what that phase contains.

    Coverage items and judged items share a denominator here rather than being
    split globally — see the module docstring for why the global split is wrong.
    """
    cov_avail, judged_avail = _phase_available(rubric, phase)
    available = cov_avail + judged_avail

    earned_core = 0.0     # must_ask + expected
    earned_bonus = 0.0
    matched: list[str] = []
    missed: list[str] = []
    missed_must_ask = False

    for item in rubric.by_phase(phase):
        item_id = item.get("id")
        kind = item.get("kind")
        if kind in EARNING_KINDS:
            if item_id in credited:
                if kind == "bonus":
                    earned_bonus += _w(item.get("weight"))
                else:
                    earned_core += _w(item.get("weight"))
                matched.append(item_id)
            elif kind != "bonus":
                missed.append(item_id)
                if kind == "must_ask":
                    missed_must_ask = True
        elif kind == "judged":
            if item_id in accepted:
                earned_core += _w(item.get("weight"))
                matched.append(item_id)
            else:
                missed.append(item_id)

    # Bonus marks compensate, which is what a bonus mark is for — but not for a
    # question the student HAD to ask. Without that second rule a phase can
    # report 100% while listing a must_ask item as missed, and a student who
    # spots that stops trusting the report.
    earned = earned_core + earned_bonus
    percent = min(earned / available, 1.0) if available > 0 else 0.0
    if missed_must_ask and available > 0:
        percent = min(percent, earned_core / available)

    return PhaseResult(
        phase=phase,
        weight=weight,
        earned=earned,
        available=available,
        percent=percent,
        matched=sorted(matched),
        missed=sorted(missed),
    )


def _score_penalties(
    rubric: Rubric,
    triggered: list[dict],
    raw_score: float,
    max_score: float,
) -> tuple[float, list[dict]]:
    """Deduct for harmful and wasteful actions, deduplicated and capped.

    A penalty is denominated in the marks of its OWN phase: ordering a CT costs
    3 out of the 13 marks available in the investigations phase, and that phase
    is worth 10% of the case. This keeps a penalty proportionate to the thing it
    sits next to, rather than to an arbitrary global scale.
    """
    seen: set[str] = set()
    items: list[dict] = []
    scaled_total = 0.0

    for entry in triggered:
        if not isinstance(entry, dict):
            continue
        rid = entry.get("rubric_id")
        item = rubric.get(rid)
        if rid in seen or item is None or item.get("kind") not in PENALTY_KINDS:
            continue
        seen.add(rid)

        phase = item.get("phase")
        cov, judged = _phase_available(rubric, phase)
        denom = cov + judged
        phase_weight = rubric.phase_weights.get(phase, 0.0)
        raw_weight = abs(_w(item.get("penalty_weight")))
        marks = (raw_weight / denom) * phase_weight * max_score if denom > 0 else 0.0
        scaled_total += marks

        items.append({
            "rubric_id": rid,
            "label": item.get("label"),
            "marks": -round(marks, 2),
            "reason": entry.get("reason") or item.get("penalty_reason"),
        })

    ceiling = raw_score * MAX_PENALTY_FRACTION
    total = min(scaled_total, ceiling)
    if scaled_total > ceiling:
        items.append({
            "rubric_id": "_floor",
            "label": "Penalty cap applied",
            "marks": 0,
            "reason": (
                f"Penalties totalling {scaled_total:.1f} marks were capped at "
                f"{ceiling:.1f} — no more than {int(MAX_PENALTY_FRACTION * 100)}% "
                "of what you earned can be taken away."
            ),
        })
    return total, items


def _all_missed(rubric: Rubric, credited: set[str], accepted: set[str]) -> list[str]:
    out = []
    for item in rubric.items.values():
        kind = item.get("kind")
        item_id = item.get("id")
        if kind in EARNING_KINDS and kind != "bonus" and item_id not in credited:
            out.append(item_id)
        elif kind == "judged" and item_id not in accepted:
            out.append(item_id)
    return sorted(out)


def _outcome(percent: float, critical_misses: list[str]) -> str:
    if percent >= DISTINCTION_MARK:
        outcome = "distinction"
    elif percent >= PASS_MARK:
        outcome = "pass"
    else:
        outcome = "fail"
    # A critical miss caps, it does not subtract. The number stays honest; the
    # verdict is where "you missed the torsion" belongs.
    if critical_misses and outcome in ("distinction", "pass"):
        return "borderline"
    return outcome


def _w(value: Any, default: float = 0.0) -> float:
    try:
        return float(value)
    except (TypeError, ValueError):
        return default
