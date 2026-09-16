"""
Loading a published case, and keeping it loaded.

A revision is immutable by trigger (migration 107), so everything derived from
one — the compiled matcher, the rubric index, the ASR keyterm list — is valid
for as long as the process lives and NEVER needs invalidating. That is the whole
payoff of the revisions table: the expensive derivations happen once per
revision rather than once per session, and correctness does not depend on
anyone remembering to flush a cache.

The cache is keyed on `revision_id` alone. The blueprint is passed in but only
read on a miss, so a caller that already has the row does not pay for a second
fetch and a caller that does not can hand over whatever it has.
"""
from __future__ import annotations

import logging
from collections import OrderedDict
from dataclasses import dataclass, field
from typing import Any

from .blueprint import (
    Rubric,
    iter_content,
    build_cue_index,
    debrief_section,
    judging_section,
    keyterms_for_case,
    rubric_index,
    section_for_phase,
    validate_blueprint,
)
from .lexicon import Lexicon, build_lexicon
from .matcher import Matcher, compile_matcher

logger = logging.getLogger(__name__)

# Bounded so a large library cannot pin every revision it has ever served in
# memory. Sessions are long and concurrency is low, so the working set is small;
# a miss costs one compile, not a request.
_MAX_CACHED_REVISIONS = 32


class BlueprintUnusableError(Exception):
    """A published revision no longer passes validation.

    Raised at session start, never mid-session. The validator and the blueprint
    version move independently: a rule added after sign-off can invalidate a
    revision that was valid when a doctor approved it. The correct response is a
    clean refusal — the route turns this into a 409 and charges no quota —
    rather than a session that half works.
    """

    def __init__(self, revision_id: str, rules: list[str]):
        self.revision_id = revision_id
        self.rules = rules
        super().__init__(
            f"Revision {revision_id} fails validation under the current rules: "
            + ", ".join(rules)
        )


@dataclass(frozen=True)
class LoadedCase:
    revision_id: str
    case_id: str
    slug: str
    title: str
    department: str
    blueprint: dict
    rubric: Rubric
    matcher: Matcher
    keyterms: tuple[str, ...]
    cue_count: int
    # content id -> the authored entry behind it, so callers never walk the
    # blueprint themselves.
    content: dict[str, dict] = field(default_factory=dict)
    # Lexicons are built lazily per phase and kept: a revision is immutable, so
    # one built at the start of a session is still correct at the end of it.
    _lexicons: dict = field(default_factory=dict, repr=False, compare=False)

    def lexicon(self, phase: str) -> Lexicon:
        if phase not in self._lexicons:
            self._lexicons[phase] = build_lexicon(self.blueprint, phase)
        return self._lexicons[phase]

    @property
    def persona(self) -> dict:
        return (self.blueprint.get("patient") or {}).get("persona") or {}

    def rubric_id_for(self, content_id: str) -> str | None:
        return (self.content.get(content_id) or {}).get("rubric_id")

    # ── Views onto the blueprint, so callers never index it directly ──────

    def section(self, phase: str) -> dict[str, Any]:
        """What a turn in this phase may see. Never `truth`, never the marking
        scheme, never an investigation's interpretation."""
        return section_for_phase(self.blueprint, phase)

    def judging(self) -> dict[str, Any]:
        """The marking scheme. Only the judge calls this, and the judge emits
        verdicts rather than prose."""
        return judging_section(self.blueprint)

    def debrief(self) -> dict[str, Any]:
        """Everything held back during the session, released once it is scored."""
        return debrief_section(self.blueprint)

    def opening(self) -> str:
        """The scene-setting line, spoken before the student says anything.

        Verbatim from the blueprint where an author wrote one, otherwise built
        from fields that are already there. Deterministic either way — there is
        no model call on the first turn, and nothing here hints at the
        diagnosis.
        """
        authored = self.blueprint.get("opening")
        if isinstance(authored, str) and authored.strip():
            return authored.strip()

        patient = self.blueprint.get("patient") or {}
        name = patient.get("display_name") or "The patient"
        setting = (
            "surgical emergency" if self.department == "surgery"
            else "medical ward"
        )
        return (
            f"You are in the {setting}. {name} has just been admitted and is "
            "waiting for you to clerk them. Introduce yourself and begin."
        )


_cache: "OrderedDict[str, LoadedCase]" = OrderedDict()


def load_revision(
    revision_id: str,
    *,
    case_id: str,
    slug: str,
    title: str,
    department: str,
    blueprint: dict,
    validate: bool = True,
) -> LoadedCase:
    """Return the compiled form of a published revision.

    `validate` re-runs the validator against the CURRENT rules. It defaults on
    because a published revision is not self-evidently still valid — see
    `BlueprintUnusableError`. Callers that have already validated (the publish
    path) can turn it off.
    """
    cached = _cache.get(revision_id)
    if cached is not None:
        _cache.move_to_end(revision_id)
        return cached

    if validate:
        result = validate_blueprint(blueprint)
        if not result.ok:
            rules = sorted({issue.rule for issue in result.errors})
            logger.error(
                "clinical case revision %s (%s) fails validation under validator "
                "rules %s; refusing to start sessions on it",
                revision_id, slug, rules,
            )
            raise BlueprintUnusableError(revision_id, rules)

    loaded = LoadedCase(
        revision_id=revision_id,
        case_id=case_id,
        slug=slug,
        title=title,
        department=department,
        blueprint=blueprint,
        rubric=rubric_index(blueprint),
        matcher=compile_matcher(blueprint),
        keyterms=tuple(keyterms_for_case(blueprint)),
        cue_count=len(build_cue_index(blueprint)),
        content={e["id"]: e for _p, e in iter_content(blueprint) if e.get("id")},
    )

    _cache[revision_id] = loaded
    _cache.move_to_end(revision_id)
    while len(_cache) > _MAX_CACHED_REVISIONS:
        _cache.popitem(last=False)
    return loaded


def cache_size() -> int:
    return len(_cache)


def clear_cache() -> None:
    """Only for tests. A revision is immutable, so production never needs this."""
    _cache.clear()
