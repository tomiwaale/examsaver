"""
The case blueprint: schema, validation, and the indexes derived from it.

A blueprint is the entire clinical truth of one case, written or AI-drafted and
then signed off by a doctor. At runtime the model never authors a clinical fact
— it paraphrases what is already here. That only holds if this module is strict,
because everything downstream trusts the shape it returns.

Three ideas carry most of the weight:

  `truth`          The diagnosis and the teaching points. This block is NEVER
                   placed in any model context. It exists for the report, the
                   judge and the reviewer. Keeping it out of the patient's and
                   the consultant's context is what stops the case being given
                   away by a model that is trying to be helpful.

  `patient_says`   Every fact carries the words the patient uses to say it.
                   This is the fallback whenever a rendered turn is rejected by
                   the leak check, and it is what `render_mode: "verbatim"`
                   returns with no model call at all. A blueprint without it is
                   not publishable, because there would be nothing safe to fall
                   back to.

  `cue`            The phrasings that elicit a fact. These drive deterministic
                   matching, which is both free and incapable of confabulating.
                   The classifier is the fallback, not the default.

Validation is deliberately two-tier. An `error` blocks publication. A `warning`
does not, because a blueprint can be clinically correct and still be thin, and a
reviewer is better placed than a regex to decide whether thin is acceptable for
a given case. `extract_doses` is the exception that proves it: doses are only
ever surfaced for explicit human confirmation, never auto-approved.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from functools import lru_cache
from typing import Any, Iterable

# Bumped when the document shape changes. Stored on the blueprint so that
# "which rules applied when this was signed off" stays answerable after the
# validator moves on without it.
BLUEPRINT_VERSION = 1

# Bumped when a rule is added or tightened. A published blueprint that was valid
# under validator 3 may be invalid under validator 4; the runtime re-check at
# session start is what catches that, and this is how it is diagnosed.
VALIDATOR_VERSION = 1

DEPARTMENTS = ("medicine", "surgery")

# The clerking phases, in the order a student works through them. `phase_weights`
# keys are drawn from this tuple and nothing else.
PHASES = (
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
    "viva",
)

# Phases whose content lives in `history` rather than in a section of its own.
HISTORY_PHASES = (
    "presenting_complaint",
    "hpc",
    "systemic_review",
    "past_history",
    "drug_history",
    "family_history",
    "social_history",
)

# `must_ask`  — omitting it loses marks and a consultant would comment.
# `expected`  — part of a complete clerking, weighted lower.
# `bonus`     — earns, but does not enlarge the denominator (see scoring.py).
# `judged`    — free text a doctor's phrasings are matched against.
# `harmful` / `wasteful` — negative marking.
ITEM_KINDS = ("must_ask", "expected", "bonus", "judged", "harmful", "wasteful")

EARNING_KINDS = frozenset({"must_ask", "expected", "bonus"})
PENALTY_KINDS = frozenset({"harmful", "wasteful"})

# The most of a case's mark that may rest on free-text judgement rather than on
# what the student demonstrably did. Judged items are scored by a model reading
# prose against doctor-written phrasings — the part a model is worst at — so a
# case that leans on them past this is an authoring problem, caught here rather
# than silently reweighted by the scorer. `scoring.judge_share` derives the
# actual figure; rule V47 enforces the ceiling.
MAX_JUDGE_SHARE = 0.35

# The Nigerian clerking proforma. Tribe and religion are here because they are
# clinically load-bearing in this setting — sickle cell prevalence, transfusion
# refusal, fasting, traditional-medicine use — and because omitting them is a
# standard mark loss in finals. A model left to its own judgement drops both as
# inappropriate, so the requirement is enforced here rather than requested in a
# prompt.
REQUIRED_BIODATA_FIELDS = (
    "name",
    "age",
    "sex",
    "tribe",
    "religion",
    "marital_status",
    "occupation",
    "residence",
    "date_of_admission",
    "informant",
    "reliability",
)

INVESTIGATION_CATEGORIES = ("bedside", "laboratory", "imaging", "special")

# Availability is a first-class field because "who is paying for this, and what
# will you do if they cannot" is a question a Nigerian consultant actually asks,
# and the case cannot support it unless the blueprint carries the answer.
AVAILABILITY_LEVELS = ("routine", "limited", "referral_only", "unavailable")

_SLUG_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")

# Dose-shaped tokens. Deliberately greedy: a false positive costs a reviewer one
# glance, a false negative puts an unreviewed dose in front of a doctor.
#
# The one narrowing is the trailing lookahead. A quantity over a volume — mmol/L,
# mg/dL, g/mL — is a concentration, which is how every lab result in a blueprint
# is written. Those are measurements a reviewer cannot act on and their noise
# buries the two or three real doses. A rate over time or weight (mg/kg, mg/kg/day)
# is still a dose and is still caught.
_DOSE_RE = re.compile(
    r"\b\d+(?:\.\d+)?\s?"
    r"(?:mcg|µg|ug|mg|g|kg|ml|mL|l|L|iu|IU|units?|mmol|mEq)"
    r"(?:\s?/\s?(?:kg|m2|day|dose|hr|h|min))*"
    r"\b(?!\s*/\s*(?:d[lL]|m[lL]|[lL])\b)",
    re.IGNORECASE,
)

_SEVERITY_ERROR = "error"
_SEVERITY_WARNING = "warning"


@dataclass(frozen=True)
class ValidationIssue:
    rule: str
    severity: str
    path: str
    message: str

    def as_dict(self) -> dict[str, str]:
        return {
            "rule": self.rule,
            "severity": self.severity,
            "path": self.path,
            "message": self.message,
        }


@dataclass
class ValidationResult:
    ok: bool
    validator_version: int
    blueprint_version: int | None
    errors: list[ValidationIssue] = field(default_factory=list)
    warnings: list[ValidationIssue] = field(default_factory=list)
    # Every dose-shaped token found anywhere, for explicit reviewer sign-off.
    # Never auto-approved: `publish_clinical_case` requires the reviewer to have
    # confirmed this list.
    doses: list[str] = field(default_factory=list)

    def as_dict(self) -> dict[str, Any]:
        return {
            "ok": self.ok,
            "validator_version": self.validator_version,
            "blueprint_version": self.blueprint_version,
            "errors": [i.as_dict() for i in self.errors],
            "warnings": [i.as_dict() for i in self.warnings],
            "doses": self.doses,
        }


class _Collector:
    """Accumulates issues so a validation run reports everything at once.

    A reviewer fixing one error at a time through eleven round trips will stop
    using the editor, so no rule short-circuits the run.
    """

    def __init__(self) -> None:
        self.errors: list[ValidationIssue] = []
        self.warnings: list[ValidationIssue] = []

    def error(self, rule: str, path: str, message: str) -> None:
        self.errors.append(ValidationIssue(rule, _SEVERITY_ERROR, path, message))

    def warn(self, rule: str, path: str, message: str) -> None:
        self.warnings.append(ValidationIssue(rule, _SEVERITY_WARNING, path, message))


# ── Validation ────────────────────────────────────────────────────────────────


def validate_blueprint(bp: Any) -> ValidationResult:
    """Check a blueprint against every rule. Never raises on malformed input.

    Called three times in a case's life, at escalating cost of being wrong:
    advisory on every save in the admin editor, as a hard gate inside
    `publish_clinical_case`, and defensively at session start against the pinned
    revision — because the validator and the blueprint version move
    independently, and a rule added after sign-off must produce a clean 409
    rather than a half-broken session.
    """
    c = _Collector()

    if not isinstance(bp, dict):
        c.error("V1", "$", "Blueprint must be a JSON object.")
        return ValidationResult(False, VALIDATOR_VERSION, None, c.errors, c.warnings, [])

    version = bp.get("blueprint_version")
    _check_envelope(bp, c)
    _check_truth(bp, c)
    _check_patient(bp, c)
    _check_history(bp, c)
    _check_examination(bp, c)
    _check_investigations(bp, c)
    _check_management(bp, c)
    _check_viva(bp, c)
    _check_scoring(bp, c)
    _check_cross_references(bp, c)

    doses = extract_doses(bp)

    return ValidationResult(
        ok=not c.errors,
        validator_version=VALIDATOR_VERSION,
        blueprint_version=version if isinstance(version, int) else None,
        errors=c.errors,
        warnings=c.warnings,
        doses=doses,
    )


def _check_envelope(bp: dict, c: _Collector) -> None:
    version = bp.get("blueprint_version")
    if not isinstance(version, int):
        c.error("V2", "$.blueprint_version", "Missing or non-integer blueprint_version.")
    elif version > BLUEPRINT_VERSION:
        c.error(
            "V2",
            "$.blueprint_version",
            f"Blueprint version {version} is newer than this server understands "
            f"({BLUEPRINT_VERSION}).",
        )

    slug = bp.get("slug")
    if not isinstance(slug, str) or not _SLUG_RE.match(slug):
        c.error("V3", "$.slug", "slug must be lowercase kebab-case, e.g. 'acute-appendicitis-01'.")

    if bp.get("department") not in DEPARTMENTS:
        c.error("V4", "$.department", f"department must be one of {list(DEPARTMENTS)}.")

    title = bp.get("title")
    if not isinstance(title, str) or not title.strip():
        c.error("V5", "$.title", "title is required.")
    elif len(title) > 120:
        c.warn("V5", "$.title", "title is long; the case card will truncate it.")


def _check_truth(bp: dict, c: _Collector) -> None:
    truth = bp.get("truth")
    if not isinstance(truth, dict):
        c.error("V6", "$.truth", "truth block is required (diagnosis and teaching points).")
        return

    diagnosis = truth.get("diagnosis")
    if not isinstance(diagnosis, str) or not diagnosis.strip():
        c.error("V6", "$.truth.diagnosis", "A case must state its diagnosis.")

    if not _nonempty_str_list(truth.get("teaching_points")):
        c.warn(
            "V7",
            "$.truth.teaching_points",
            "No teaching points. The report has nothing to tell the student the case was about.",
        )


def _check_patient(bp: dict, c: _Collector) -> None:
    patient = bp.get("patient")
    if not isinstance(patient, dict):
        c.error("V8", "$.patient", "patient block is required.")
        return

    biodata = patient.get("biodata")
    if not isinstance(biodata, dict):
        c.error("V8", "$.patient.biodata", "patient.biodata is required.")
        return

    for field_name in REQUIRED_BIODATA_FIELDS:
        entry = biodata.get(field_name)
        if not isinstance(entry, dict):
            c.error(
                "V9",
                f"$.patient.biodata.{field_name}",
                f"Bio-data field '{field_name}' is missing. The Nigerian clerking proforma "
                "requires it and students are marked on it.",
            )
            continue
        _check_fact(entry, f"$.patient.biodata.{field_name}", c, rule="V10")

    keyterms = bp.get("asr_keyterms")
    if keyterms is not None and not _nonempty_str_list(keyterms):
        c.error("V50", "$.asr_keyterms", "asr_keyterms must be a list of non-empty strings.")

    persona = patient.get("persona")
    if not isinstance(persona, dict):
        c.warn(
            "V11",
            "$.patient.persona",
            "No persona. The patient will answer correctly but flatly, in no particular voice.",
        )


def _check_history(bp: dict, c: _Collector) -> None:
    history = bp.get("history")
    if not isinstance(history, dict):
        c.error("V12", "$.history", "history block is required.")
        return

    for phase in HISTORY_PHASES:
        entries = history.get(phase)
        if entries is None:
            c.warn("V13", f"$.history.{phase}", f"No '{phase}' content; the phase will be empty.")
            continue
        if not isinstance(entries, list) or not entries:
            c.error("V13", f"$.history.{phase}", f"history.{phase} must be a non-empty list.")
            continue
        for idx, entry in enumerate(entries):
            path = f"$.history.{phase}[{idx}]"
            if not isinstance(entry, dict):
                c.error("V13", path, "History entry must be an object.")
                continue
            _check_fact(entry, path, c, rule="V14", require_cue=True)


def _check_fact(entry: dict, path: str, c: _Collector, *, rule: str, require_cue: bool = False) -> None:
    """A fact is an id, the words the patient uses, and how it is elicited."""
    if not _is_id(entry.get("id")):
        c.error(rule, f"{path}.id", "Every fact needs a stable snake_case id.")

    says = entry.get("patient_says")
    if not isinstance(says, str) or not says.strip():
        c.error(
            rule,
            f"{path}.patient_says",
            "patient_says is required — it is the text the renderer falls back to when a "
            "generated turn is rejected, and there must always be something safe to say.",
        )

    if require_cue and not _nonempty_str_list(entry.get("cue")):
        c.error(
            rule,
            f"{path}.cue",
            "At least one cue phrase is required. Without it this fact can only ever be "
            "reached by the classifier, which is the fallback, not the default.",
        )


def _check_examination(bp: dict, c: _Collector) -> None:
    exam = bp.get("examination")
    if not isinstance(exam, dict):
        c.error("V15", "$.examination", "examination block is required.")
        return

    general = exam.get("general")
    if not isinstance(general, list) or not general:
        c.error(
            "V16",
            "$.examination.general",
            "General examination is required — pallor, jaundice, cyanosis, clubbing, "
            "lymphadenopathy, oedema, dehydration and vitals are marked before any system is.",
        )

    systems = exam.get("systems")
    if not isinstance(systems, dict) or not systems:
        c.error("V17", "$.examination.systems", "At least one examined system is required.")
        systems = {}

    groups: list[tuple[str, Any]] = [("general", general)]
    groups += [(f"systems.{name}", items) for name, items in systems.items()]

    for group_name, items in groups:
        if not isinstance(items, list):
            continue
        for idx, item in enumerate(items):
            path = f"$.examination.{group_name}[{idx}]"
            if not isinstance(item, dict):
                c.error("V18", path, "Examination entry must be an object.")
                continue
            if not _is_id(item.get("id")):
                c.error("V18", f"{path}.id", "Examination entry needs a stable snake_case id.")
            if not isinstance(item.get("label"), str) or not item["label"].strip():
                c.error("V18", f"{path}.label", "Examination entry needs a label for the picker.")
            finding = item.get("finding")
            if not isinstance(finding, str) or not finding.strip():
                c.error(
                    "V18",
                    f"{path}.finding",
                    "Examination entry needs a finding. This is returned verbatim with no "
                    "model call, so an absent finding has nothing to fall back to.",
                )
            if not _nonempty_str_list(item.get("cue")):
                c.error(
                    "V48",
                    f"{path}.cue",
                    "Examination entry needs spoken cue phrases. The student ASKS for this "
                    "out loud — \"let me check for pallor\" — so without cues the request "
                    "can only reach the classifier, and a manoeuvre it mishears is a scored "
                    "item silently lost.",
                )


def _check_investigations(bp: dict, c: _Collector) -> None:
    investigations = bp.get("investigations")
    if not isinstance(investigations, list) or not investigations:
        c.error("V19", "$.investigations", "At least one investigation is required.")
        return

    any_indicated = False
    for idx, inv in enumerate(investigations):
        path = f"$.investigations[{idx}]"
        if not isinstance(inv, dict):
            c.error("V19", path, "Investigation must be an object.")
            continue

        if not _is_id(inv.get("id")):
            c.error("V19", f"{path}.id", "Investigation needs a stable snake_case id.")
        if not isinstance(inv.get("label"), str) or not inv["label"].strip():
            c.error("V19", f"{path}.label", "Investigation needs a label for the picker.")

        if inv.get("category") not in INVESTIGATION_CATEGORIES:
            c.error(
                "V20",
                f"{path}.category",
                f"category must be one of {list(INVESTIGATION_CATEGORIES)}.",
            )

        result = inv.get("result")
        if not isinstance(result, str) or not result.strip():
            c.error(
                "V21",
                f"{path}.result",
                "Investigation needs a result. It is returned verbatim with no model call.",
            )

        if not _nonempty_str_list(inv.get("cue")):
            c.error(
                "V49",
                f"{path}.cue",
                "Investigation needs spoken cue phrases. The student REQUESTS this out "
                "loud, and abbreviations are how they say it — \"FBC\", \"E U Cr\", "
                "\"group and save\". List the spoken forms, not just the formal label.",
            )

        if inv.get("availability") not in AVAILABILITY_LEVELS:
            c.error(
                "V22",
                f"{path}.availability",
                f"availability must be one of {list(AVAILABILITY_LEVELS)} — the consultant "
                "cannot ask the resource question without it.",
            )

        if inv.get("cost_naira") is None:
            c.warn(
                "V23",
                f"{path}.cost_naira",
                "No cost. Investigation stewardship cannot be discussed for this item.",
            )

        if inv.get("indicated") is True:
            any_indicated = True

    if not any_indicated:
        c.error(
            "V24",
            "$.investigations",
            "No investigation is marked indicated: true, so there is no correct answer to find.",
        )


def _check_management(bp: dict, c: _Collector) -> None:
    mgmt = bp.get("management")
    if not isinstance(mgmt, dict):
        c.error("V25", "$.management", "management block is required.")
        return

    for section in ("immediate", "definitive"):
        if not _nonempty_str_list(mgmt.get(section)):
            c.error(
                "V26",
                f"$.management.{section}",
                f"management.{section} is required and must be a non-empty list of steps.",
            )

    for section in ("supportive", "follow_up", "complications"):
        if not _nonempty_str_list(mgmt.get(section)):
            c.warn("V27", f"$.management.{section}", f"No {section} steps recorded.")


def _check_viva(bp: dict, c: _Collector) -> None:
    viva = bp.get("viva")
    if not isinstance(viva, list) or not viva:
        c.error("V28", "$.viva", "At least one viva question is required.")
        return

    if len(viva) < 4:
        c.warn(
            "V29",
            "$.viva",
            "Fewer than four viva questions; the consultant will run out and repeat itself.",
        )

    for idx, q in enumerate(viva):
        path = f"$.viva[{idx}]"
        if not isinstance(q, dict):
            c.error("V28", path, "Viva entry must be an object.")
            continue
        if not _is_id(q.get("id")):
            c.error("V28", f"{path}.id", "Viva entry needs a stable snake_case id.")
        if not isinstance(q.get("question"), str) or not q["question"].strip():
            c.error("V28", f"{path}.question", "Viva entry needs a question.")
        if not isinstance(q.get("model_answer"), str) or not q["model_answer"].strip():
            c.error(
                "V28",
                f"{path}.model_answer",
                "Viva entry needs a model answer — it is what the report shows the student.",
            )
        if not _nonempty_str_list(q.get("accept_if")):
            c.error(
                "V30",
                f"{path}.accept_if",
                "Viva entry needs accept_if phrasings. The judge rules against doctor-written "
                "text, never against its own opinion of the answer.",
            )


def _check_scoring(bp: dict, c: _Collector) -> None:
    scoring = bp.get("scoring")
    if not isinstance(scoring, dict):
        c.error("V31", "$.scoring", "scoring block is required.")
        return

    weights = scoring.get("phase_weights")
    if not isinstance(weights, dict) or not weights:
        c.error("V32", "$.scoring.phase_weights", "phase_weights is required.")
        weights = {}
    else:
        for phase in weights:
            if phase not in PHASES:
                c.error(
                    "V32",
                    f"$.scoring.phase_weights.{phase}",
                    f"Unknown phase '{phase}'. Must be one of {list(PHASES)}.",
                )
        total = sum(_as_float(v) for v in weights.values())
        if abs(total - 1.0) > 0.001:
            c.error(
                "V33",
                "$.scoring.phase_weights",
                f"phase_weights must sum to 1.0; they sum to {total:.4f}.",
            )

    items = scoring.get("items")
    if not isinstance(items, list) or not items:
        c.error("V34", "$.scoring.items", "scoring.items is required and must be non-empty.")
        return

    seen_ids: set[str] = set()
    for idx, item in enumerate(items):
        path = f"$.scoring.items[{idx}]"
        if not isinstance(item, dict):
            c.error("V34", path, "Rubric item must be an object.")
            continue

        item_id = item.get("id")
        if not _is_id(item_id):
            c.error("V34", f"{path}.id", "Rubric item needs a stable snake_case id.")
        elif item_id in seen_ids:
            c.error("V35", f"{path}.id", f"Duplicate rubric item id '{item_id}'.")
        else:
            seen_ids.add(item_id)

        if not isinstance(item.get("label"), str) or not item["label"].strip():
            c.error("V34", f"{path}.label", "Rubric item needs a label; the report shows it.")

        kind = item.get("kind")
        if kind not in ITEM_KINDS:
            c.error("V36", f"{path}.kind", f"kind must be one of {list(ITEM_KINDS)}.")

        phase = item.get("phase")
        if phase not in PHASES:
            c.error("V37", f"{path}.phase", f"Unknown phase '{phase}'.")
        elif weights and phase not in weights:
            c.error(
                "V37",
                f"{path}.phase",
                f"Item is in phase '{phase}', which has no weight, so it can never score.",
            )

        if kind in PENALTY_KINDS:
            if _as_float(item.get("penalty_weight")) <= 0:
                c.error(
                    "V38",
                    f"{path}.penalty_weight",
                    "Penalty items need a positive penalty_weight.",
                )
            if not isinstance(item.get("penalty_reason"), str):
                c.warn(
                    "V38",
                    f"{path}.penalty_reason",
                    "No penalty_reason; the student is told they lost a mark but not why.",
                )
        elif kind in EARNING_KINDS:
            if _as_float(item.get("weight")) <= 0:
                c.error("V39", f"{path}.weight", "Earning items need a positive weight.")
        elif kind == "judged":
            if _as_float(item.get("weight")) <= 0:
                c.error("V39", f"{path}.weight", "Judged items need a positive weight.")
            if not _nonempty_str_list(item.get("accept_if")):
                c.error(
                    "V40",
                    f"{path}.accept_if",
                    "Judged items need accept_if phrasings written by a doctor.",
                )

    _check_phase_has_must_ask(items, c)
    _check_judge_share(items, weights, c)

    critical = scoring.get("critical_items", [])
    if not isinstance(critical, list):
        c.error("V41", "$.scoring.critical_items", "critical_items must be a list of rubric ids.")
    else:
        for cid in critical:
            if cid not in seen_ids:
                c.error(
                    "V41",
                    "$.scoring.critical_items",
                    f"critical_items references unknown rubric id '{cid}'.",
                )
            else:
                item = next(i for i in items if isinstance(i, dict) and i.get("id") == cid)
                if item.get("kind") not in EARNING_KINDS:
                    c.error(
                        "V42",
                        "$.scoring.critical_items",
                        f"'{cid}' is a critical item but its kind is '{item.get('kind')}'. "
                        "Only something the student can earn may be critical.",
                    )


def _check_phase_has_must_ask(items: list, c: _Collector) -> None:
    """Core history phases must each have something that actually matters.

    A phase weighted at 15% whose items are all `expected` gives a student no
    signal about what a consultant would have pulled them up on.
    """
    core = ("hpc", "past_history", "drug_history", "social_history")
    by_phase: dict[str, set[str]] = {}
    for item in items:
        if isinstance(item, dict) and item.get("phase") in PHASES:
            by_phase.setdefault(item["phase"], set()).add(item.get("kind"))

    for phase in core:
        kinds = by_phase.get(phase)
        if kinds is None:
            continue
        if "must_ask" not in kinds:
            c.warn(
                "V43",
                f"$.scoring.items[phase={phase}]",
                f"No must_ask item in '{phase}'. Nothing in this phase will be reported as a "
                "miss, however little the student asks.",
            )


def _check_judge_share(items: list, weights: dict, c: _Collector) -> None:
    """How much of the mark rests on free-text judgement.

    Derived the same way `scoring` composes it: within each phase, coverage and
    judged items share a denominator, so a phase contributes its judged
    proportion of its own weight. A case over the ceiling needs more items the
    student can be seen to have done, not a bigger judge.
    """
    if not weights:
        return

    share = 0.0
    for phase, weight in weights.items():
        cov = judged = 0.0
        for item in items:
            if not isinstance(item, dict) or item.get("phase") != phase:
                continue
            kind = item.get("kind")
            if kind in EARNING_KINDS and kind != "bonus":
                cov += _as_float(item.get("weight"))
            elif kind == "judged":
                judged += _as_float(item.get("weight"))
        denom = cov + judged
        if denom > 0:
            share += (judged / denom) * _as_float(weight)

    if share > MAX_JUDGE_SHARE:
        c.error(
            "V47",
            "$.scoring",
            f"{share * 100:.0f}% of the mark rests on judged free text, above the "
            f"{MAX_JUDGE_SHARE * 100:.0f}% ceiling. Add rubric items the student can be "
            "seen to have done, or lower the weight of the judged ones.",
        )
    elif share > MAX_JUDGE_SHARE * 0.85:
        c.warn(
            "V47",
            "$.scoring",
            f"{share * 100:.0f}% of the mark rests on judged free text, close to the "
            f"{MAX_JUDGE_SHARE * 100:.0f}% ceiling.",
        )


def _check_cross_references(bp: dict, c: _Collector) -> None:
    """Every rubric_id on a content item must exist, and vice versa."""
    scoring = bp.get("scoring")
    if not isinstance(scoring, dict):
        return
    items = scoring.get("items")
    if not isinstance(items, list):
        return

    rubric_ids = {i["id"] for i in items if isinstance(i, dict) and _is_id(i.get("id"))}
    referenced: set[str] = set()
    content_ids: set[str] = set()
    duplicates: set[str] = set()

    for path, entry in _iter_content(bp):
        entry_id = entry.get("id")
        if _is_id(entry_id):
            if entry_id in content_ids:
                duplicates.add(entry_id)
            content_ids.add(entry_id)

        rid = entry.get("rubric_id")
        if rid is None:
            continue
        referenced.add(rid)
        if rid not in rubric_ids:
            c.error(
                "V44",
                f"{path}.rubric_id",
                f"rubric_id '{rid}' does not exist in scoring.items, so eliciting this fact "
                "would earn nothing.",
            )

    for dup in sorted(duplicates):
        c.error("V45", "$", f"Duplicate content id '{dup}'. Ids must be unique across the case.")

    # An earning rubric item nothing can satisfy is a mark the student cannot
    # reach. A warning rather than an error, because judged items and viva items
    # are legitimately satisfied by free text rather than by a content entry.
    for item in items:
        if not isinstance(item, dict):
            continue
        if item.get("kind") not in EARNING_KINDS:
            continue
        if item.get("phase") in ("summary", "differential", "management", "viva"):
            continue
        if item.get("id") not in referenced:
            c.warn(
                "V46",
                "$.scoring.items",
                f"Rubric item '{item.get('id')}' is not referenced by any fact, examination or "
                "investigation, so nothing the student does can match it.",
            )


# ── Derived indexes ───────────────────────────────────────────────────────────


def _iter_content(bp: dict) -> Iterable[tuple[str, dict]]:
    """Walk every addressable content entry, yielding (json path, entry)."""
    patient = bp.get("patient")
    if isinstance(patient, dict) and isinstance(patient.get("biodata"), dict):
        for name, entry in patient["biodata"].items():
            if isinstance(entry, dict):
                yield f"$.patient.biodata.{name}", entry

    history = bp.get("history")
    if isinstance(history, dict):
        for phase, entries in history.items():
            if isinstance(entries, list):
                for idx, entry in enumerate(entries):
                    if isinstance(entry, dict):
                        yield f"$.history.{phase}[{idx}]", entry

    exam = bp.get("examination")
    if isinstance(exam, dict):
        if isinstance(exam.get("general"), list):
            for idx, entry in enumerate(exam["general"]):
                if isinstance(entry, dict):
                    yield f"$.examination.general[{idx}]", entry
        if isinstance(exam.get("systems"), dict):
            for system, entries in exam["systems"].items():
                if isinstance(entries, list):
                    for idx, entry in enumerate(entries):
                        if isinstance(entry, dict):
                            yield f"$.examination.systems.{system}[{idx}]", entry

    if isinstance(bp.get("investigations"), list):
        for idx, entry in enumerate(bp["investigations"]):
            if isinstance(entry, dict):
                yield f"$.investigations[{idx}]", entry

    if isinstance(bp.get("viva"), list):
        for idx, entry in enumerate(bp["viva"]):
            if isinstance(entry, dict):
                yield f"$.viva[{idx}]", entry


def iter_content(bp: dict) -> list[tuple[str, dict]]:
    """Public, materialised form of the content walk."""
    return list(_iter_content(bp))


def build_cue_index(bp: dict) -> dict[str, str]:
    """Map every normalised cue phrase to the content id it elicits.

    Built once per immutable revision and cached by the caller. Later cues never
    overwrite earlier ones, so a phrase shared by two facts resolves to the one
    declared first — deterministic, and visible to the reviewer in document
    order rather than depending on dict iteration.
    """
    index: dict[str, str] = {}
    for _path, entry in _iter_content(bp):
        entry_id = entry.get("id")
        if not _is_id(entry_id):
            continue
        for cue in entry.get("cue") or []:
            if not isinstance(cue, str):
                continue
            key = normalise(cue)
            if key and key not in index:
                index[key] = entry_id
    return index


def section_for_phase(bp: dict, phase: str) -> dict[str, Any]:
    """The slice of the blueprint a given phase's turns may see.

    Context budgeting is char-based here as everywhere else in this codebase
    (`generator._truncate` assumes ~4 chars per token; nothing counts tokens).
    Shipping only the active phase's section rather than the whole blueprint is
    what keeps a forty-turn history affordable.

    Two things are never included, at any phase, by construction:

      `truth`                   the diagnosis and teaching points. A model handed
                                these will give the case away while trying to be
                                helpful.
      `accept_if` / `reject_if` the marking scheme. The consultant streams
                                straight to the student, so a model that can see
                                what earns the mark can hand it over. The judge
                                gets these from `judging_section` instead, and
                                the judge emits verdicts, never prose.

    The viva model answers DO reach the consultant, because a consultant who
    does not know the answer cannot correct a wrong one — and correcting the
    student after they have answered is the point of a viva, not a leak.
    """
    history = bp.get("history") if isinstance(bp.get("history"), dict) else {}

    if phase == "biodata":
        patient = bp.get("patient") if isinstance(bp.get("patient"), dict) else {}
        return {"biodata": patient.get("biodata", {}), "persona": patient.get("persona", {})}

    if phase in HISTORY_PHASES:
        return {phase: history.get(phase, [])}

    if phase == "examination":
        return {"examination": bp.get("examination", {})}

    if phase == "investigations":
        investigations = (
            bp.get("investigations") if isinstance(bp.get("investigations"), list) else []
        )
        return {
            "investigations": [
                {k: v for k, v in inv.items() if k not in DEBRIEF_ONLY_KEYS}
                for inv in investigations
                if isinstance(inv, dict)
            ]
        }

    if phase == "management":
        return {"management": bp.get("management", {})}

    if phase == "viva":
        viva = bp.get("viva") if isinstance(bp.get("viva"), list) else []
        return {
            "viva": [
                {k: v for k, v in q.items() if k not in ("accept_if", "reject_if")}
                for q in viva
                if isinstance(q, dict)
            ]
        }

    return {}


# Keys that carry the marking scheme. Stripped from anything a generating model
# can see, and asserted against in the tests so a future field cannot quietly
# join the payload.
MARKING_SCHEME_KEYS = ("accept_if", "reject_if")

# Keys that belong to the debrief, not to the live session. An investigation's
# `interpretation` says what the result means — "neutrophil leucocytosis,
# consistent with acute appendicitis" — which is the answer. Handing it back when
# the student orders the test ends the case at the first blood count. It is
# written for the report, and `debrief_section` is where it is read.
DEBRIEF_ONLY_KEYS = ("interpretation",)


def debrief_section(bp: dict) -> dict[str, Any]:
    """Everything held back during the session, released once it is scored.

    This is the only accessor that returns `truth`. It feeds the report and the
    model-clerking comparison, both of which are rendered after `finish`, when
    there is nothing left to give away.
    """
    investigations = (
        bp.get("investigations") if isinstance(bp.get("investigations"), list) else []
    )
    return {
        "truth": bp.get("truth", {}),
        "management": bp.get("management", {}),
        "interpretations": {
            inv["id"]: inv.get("interpretation")
            for inv in investigations
            if isinstance(inv, dict) and _is_id(inv.get("id")) and inv.get("interpretation")
        },
        "viva": [
            {k: v for k, v in q.items() if k not in MARKING_SCHEME_KEYS}
            for q in (bp.get("viva") or [])
            if isinstance(q, dict)
        ],
    }


def judging_section(bp: dict) -> dict[str, Any]:
    """Everything the judge rules against, and nothing else.

    Separate from `section_for_phase` because the judge is the one caller that
    must see the marking scheme. It returns binary verdicts rather than prose,
    so what it sees never reaches the student.
    """
    scoring = bp.get("scoring") if isinstance(bp.get("scoring"), dict) else {}
    items = scoring.get("items") if isinstance(scoring.get("items"), list) else []
    viva = bp.get("viva") if isinstance(bp.get("viva"), list) else []

    return {
        "judged_items": [
            i for i in items if isinstance(i, dict) and i.get("kind") == "judged"
        ],
        "viva": [q for q in viva if isinstance(q, dict)],
    }


# ── The rubric ────────────────────────────────────────────────────────────────


@dataclass(frozen=True)
class Rubric:
    """A structured view over `scoring`, so nothing else indexes it by hand.

    Built from an immutable published revision, so the caller caches it by
    `revision_id` and it never needs invalidating.

    Two accessors below are the ones that matter, and they are deliberately not
    the same list:

      `ids_for_phase`     the classifier's CLOSED ENUM — the only ids it may
                          return. This is what makes confabulating an id
                          impossible rather than unlikely.
      `digest_for_phase`  what the classifier's prompt actually embeds: id and
                          label only, never the weight.

    Withholding the weights is not tidiness. A model that can see one item is
    worth 4 marks and its neighbour 1 will reach for the 4, and the bias is
    invisible in the output because both are legal ids. It never sees them.
    """

    items: dict[str, dict]
    phase_weights: dict[str, float]
    critical_items: tuple[str, ...]
    max_score: float

    # ── Lookup ────────────────────────────────────────────────────────────

    def get(self, item_id: str) -> dict | None:
        return self.items.get(item_id)

    def label(self, item_id: str) -> str:
        item = self.items.get(item_id) or {}
        return item.get("label") or item_id

    def kind(self, item_id: str) -> str | None:
        item = self.items.get(item_id)
        return item.get("kind") if item else None

    def weight(self, item_id: str) -> float:
        """Positive for an earning item, negative for a penalty, 0 if unknown."""
        item = self.items.get(item_id)
        if not item:
            return 0.0
        if item.get("kind") in PENALTY_KINDS:
            return -abs(_as_float(item.get("penalty_weight")))
        return _as_float(item.get("weight"))

    def phase_of(self, item_id: str) -> str | None:
        item = self.items.get(item_id)
        return item.get("phase") if item else None

    def is_critical(self, item_id: str) -> bool:
        return item_id in self.critical_items

    # ── Grouping ──────────────────────────────────────────────────────────

    def by_phase(self, phase: str) -> list[dict]:
        return [i for i in self.items.values() if i.get("phase") == phase]

    def of_kind(self, *kinds: str) -> list[dict]:
        wanted = set(kinds)
        return [i for i in self.items.values() if i.get("kind") in wanted]

    @property
    def earning(self) -> list[dict]:
        return [i for i in self.items.values() if i.get("kind") in EARNING_KINDS]

    @property
    def penalties(self) -> list[dict]:
        return [i for i in self.items.values() if i.get("kind") in PENALTY_KINDS]

    @property
    def judged(self) -> list[dict]:
        return [i for i in self.items.values() if i.get("kind") == "judged"]

    # ── The classifier's contract ─────────────────────────────────────────

    def ids_for_phase(self, phase: str) -> tuple[str, ...]:
        """The closed enum the classifier may return while in `phase`.

        Judged items are excluded: they are ruled on by the judge against
        doctor-written phrasings, not matched from an utterance. Penalties are
        INCLUDED — the classifier is how "they asked for a CT" is detected, and
        a penalty nobody can trigger is a penalty that never fires.

        Scoped to one phase rather than the whole case, which takes the enum
        from about a hundred ids to twenty. That is both cheaper and more
        accurate: most of the classifier's plausible confusions are with items
        from a phase the student is not in.
        """
        return tuple(
            sorted(
                i["id"]
                for i in self.items.values()
                if i.get("phase") == phase
                and i.get("kind") in (EARNING_KINDS | PENALTY_KINDS)
                and _is_id(i.get("id"))
            )
        )

    def digest_for_phase(self, phase: str) -> list[dict[str, str]]:
        """What the classifier's prompt embeds: id and label, nothing else.

        No weights, no kinds, no penalty flags — see the class docstring.
        """
        return [
            {"id": i["id"], "label": i.get("label") or i["id"]}
            for i in sorted(self.by_phase(phase), key=lambda x: x.get("id", ""))
            if _is_id(i.get("id"))
            and i.get("kind") in (EARNING_KINDS | PENALTY_KINDS)
        ]

    def all_ids(self) -> tuple[str, ...]:
        return tuple(sorted(self.items))


def rubric_index(bp: dict) -> Rubric:
    """Build the rubric view. Tolerates a malformed blueprint by returning an
    empty rubric rather than raising — the runtime re-validates at session start
    and turns a bad revision into a clean 409, and a scorer that explodes here
    would lose a student's whole session instead.
    """
    scoring = bp.get("scoring") if isinstance(bp.get("scoring"), dict) else {}
    raw_items = scoring.get("items") if isinstance(scoring.get("items"), list) else []

    items: dict[str, dict] = {}
    for item in raw_items:
        if isinstance(item, dict) and _is_id(item.get("id")):
            items.setdefault(item["id"], item)

    weights = scoring.get("phase_weights")
    phase_weights = (
        {k: _as_float(v) for k, v in weights.items() if k in PHASES}
        if isinstance(weights, dict)
        else {}
    )

    critical = scoring.get("critical_items")
    critical_items = tuple(
        c for c in critical if isinstance(c, str) and c in items
    ) if isinstance(critical, list) else ()

    return Rubric(
        items=items,
        phase_weights=phase_weights,
        critical_items=critical_items,
        max_score=_as_float(scoring.get("max_score")) or 100.0,
    )


# ── ASR keyterms ──────────────────────────────────────────────────────────────

# Deepgram caps keyterm prompting at 100 terms and 500 tokens per request.
_KEYTERM_LIMIT = 100
_KEYTERM_TOKEN_BUDGET = 500

# Words that are capitalised because they start a sentence, not because they are
# names. Cheap filter; the real proper nouns in a case are mid-sentence.
_SENTENCE_SPLIT = re.compile(r"(?<=[.!?])\s+|\n+")
_WORD = re.compile(r"[A-Za-z][A-Za-z'\u2019-]+")

# Clinical English that nova-3-medical already handles well. Boosting these
# spends the budget without buying accuracy.
_KEYTERM_STOPWORDS = frozenset({
    "the", "this", "that", "there", "then", "they", "he", "she", "his", "her",
    "it", "no", "not", "yes", "and", "but", "if", "for", "with", "without",
    "patient", "pain", "history", "examination", "blood", "normal", "abnormal",
    "positive", "negative", "left", "right", "both", "present", "absent",
    "give", "given", "take", "taken", "since", "after", "before", "during",
    "first", "second", "third", "one", "two", "three", "doctor", "hospital",
    "yesterday", "today", "morning", "night", "week", "day", "days", "months",
    "i", "my", "me", "you", "your", "we", "our", "a", "an", "of", "in", "on",
    "at", "to", "is", "are", "was", "were", "has", "have", "had", "do", "does",
    "did", "can", "could", "would", "should", "will", "what", "when", "where",
    "how", "why", "who", "any", "all", "some", "only", "very", "more", "most",
    # Proper nouns that are common English and need no boost. The curated
    # `asr_keyterms` list is where a reviewer adds what this misses.
    "english", "nigerian", "nigeria", "state", "christian", "catholic",
    "muslim", "celsius", "accounting", "general", "appearance",
})


def keyterms_for_case(bp: dict, limit: int = _KEYTERM_LIMIT) -> list[str]:
    """Vocabulary to boost in the speech recogniser for this case.

    The student speaks, so a word the recogniser mangles is a mark lost for a
    question they actually asked — a silent failure, and the worst kind in a
    scored product. Deepgram's keyterm prompting is the lever, and a blueprint
    already enumerates precisely the vocabulary at risk.

    Three sources, in priority order, because the budget is 100 terms:

      1. `asr_keyterms`, author-curated. A reviewer knows that "agbo" and
         "Nsukka" will be mangled and that "vomiting" will not. Nothing
         automatic beats that, so it goes first and is never truncated away by
         the heuristics below.
      2. Investigation and examination labels. These are multi-word clinical
         phrases the student says ALOUD to request something — "erect abdominal
         X-ray", "Rovsing's sign" — and mishearing one costs a scored item.
      3. Mid-sentence capitalised words: eponyms, drugs, tribes, places
         (McBurney, Rovsing, Igbo, Enugu, Salmonella). Sentence-initial
         capitals are skipped, since those are just sentences.

    Common clinical English is deliberately excluded: nova-3-medical already
    knows it, and every wasted slot is one a genuinely hard word could have had.
    """
    seen: set[str] = set()
    out: list[str] = []
    budget = _KEYTERM_TOKEN_BUDGET

    def push(term: Any) -> bool:
        """Returns False once the budget is spent."""
        nonlocal budget
        if not isinstance(term, str):
            return True
        # "Abdomen — inspection" is a label, not an utterance: nobody says the
        # dash. Keep the head, which is the part a student actually speaks.
        term = re.split(r"\s+[\u2014\u2013]\s+", term)[0]
        term = " ".join(term.split()).strip(" .,;:'\"")
        if not term or len(term) < 3:
            return True
        key = term.lower()
        if key in seen or key in _KEYTERM_STOPWORDS:
            return True
        # Roughly a token per word, plus one for anything hyphenated or
        # possessive — the cap is on tokens, not terms.
        cost = len(term.split()) + term.count("-") + term.count("'")
        if len(out) >= limit or budget - cost < 0:
            return False
        seen.add(key)
        out.append(term)
        budget -= cost
        return True

    # 1. Author-curated.
    for term in bp.get("asr_keyterms") or []:
        if not push(term):
            return out

    # 2. What the student says aloud to request something.
    for inv in bp.get("investigations") or []:
        if isinstance(inv, dict) and not push(inv.get("label")):
            return out
    exam = bp.get("examination") if isinstance(bp.get("examination"), dict) else {}
    groups = [exam.get("general") or []]
    groups += list((exam.get("systems") or {}).values())
    for group in groups:
        for item in group if isinstance(group, list) else []:
            if isinstance(item, dict) and not push(item.get("label")):
                return out

    # 3. Proper nouns and eponyms, from everything the case says out loud.
    for term in _proper_nouns(bp):
        if not push(term):
            return out

    return out


def _proper_nouns(bp: dict) -> list[str]:
    """Mid-sentence capitalised words, in document order, deduplicated."""
    found: list[str] = []
    seen: set[str] = set()

    def scan(text: str) -> None:
        for sentence in _SENTENCE_SPLIT.split(text):
            words = _WORD.findall(sentence)
            for word in words[1:]:          # skip the sentence-initial capital
                if not word[0].isupper() or word.isupper():
                    continue
                key = word.lower()
                if key in seen or key in _KEYTERM_STOPWORDS:
                    continue
                seen.add(key)
                found.append(word)

    def walk(node: Any) -> None:
        if isinstance(node, dict):
            for key, value in node.items():
                if key in ("id", "rubric_id", "slug", "department"):
                    continue
                walk(value)
        elif isinstance(node, list):
            for value in node:
                walk(value)
        elif isinstance(node, str):
            scan(node)

    walk(bp)
    return found


def fact_universe(bp: dict, phase: str) -> list[str]:
    """Every clinical proposition a turn in this phase is permitted to assert.

    This is the input to the leak check in `lexicon.py`. It is derived rather
    than authored so that it cannot drift from the blueprint it is meant to
    bound.
    """
    texts: list[str] = []
    section = section_for_phase(bp, phase)

    def collect(node: Any) -> None:
        if isinstance(node, dict):
            for key, value in node.items():
                if key in ("cue", "rubric_id", "id"):
                    continue
                collect(value)
        elif isinstance(node, list):
            for value in node:
                collect(value)
        elif isinstance(node, str) and node.strip():
            texts.append(node)

    collect(section)
    return texts


def extract_doses(node: Any) -> list[str]:
    """Every dose-shaped token in the blueprint, deduplicated, in document order.

    Surfaced for explicit reviewer confirmation and never auto-approved. The
    runtime counterpart scans generated consultant text against this list and
    strips anything not traceable to it — a wrong dose in front of a doctor is
    the single highest-consequence failure this feature has.
    """
    found: list[str] = []
    seen: set[str] = set()

    def walk(value: Any) -> None:
        if isinstance(value, dict):
            for key, child in value.items():
                if key in ("cue", "id", "rubric_id"):
                    continue
                walk(child)
        elif isinstance(value, list):
            for child in value:
                walk(child)
        elif isinstance(value, str):
            for match in _DOSE_RE.findall(value):
                token = match if isinstance(match, str) else match[0]
                key = normalise(token)
                if key and key not in seen:
                    seen.add(key)
                    found.append(token.strip())

    walk(node)
    return found


@lru_cache(maxsize=512)
def _normalise_cached(text: str) -> str:
    collapsed = re.sub(r"[^a-z0-9\s]+", " ", text.lower())
    return re.sub(r"\s+", " ", collapsed).strip()


def normalise(text: str) -> str:
    """Lowercase, strip punctuation, collapse whitespace.

    Used for cue lookup and for the evidence-span check in the classifier, so
    both sides must normalise identically — hence one function rather than two
    similar ones.
    """
    if not isinstance(text, str):
        return ""
    return _normalise_cached(text)


# ── Small helpers ─────────────────────────────────────────────────────────────


def _is_id(value: Any) -> bool:
    return isinstance(value, str) and bool(re.match(r"^[a-z0-9]+(?:_[a-z0-9]+)*$", value))


def _nonempty_str_list(value: Any) -> bool:
    return (
        isinstance(value, list)
        and bool(value)
        and all(isinstance(v, str) and v.strip() for v in value)
    )


def _as_float(value: Any) -> float:
    try:
        return float(value)
    except (TypeError, ValueError):
        return 0.0
