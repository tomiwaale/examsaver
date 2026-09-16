"""
Session plumbing: the revision loader, and the quota gate.

Routes are not exercised over HTTP here — that is the house convention, and it
is why the interesting logic lives in functions that can be called directly.
"""
import copy
import json
import os
import unittest

from fastapi import HTTPException

from app.services import plan_enforcement
from app.services.case_engine import library

SEED_PATH = os.path.join(
    os.path.dirname(__file__), "..", "..", "supabase", "seed", "clinical_cases",
    "acute_appendicitis_01.json",
)


def load_seed() -> dict:
    with open(SEED_PATH, encoding="utf-8") as fh:
        return json.load(fh)


def _limits(**overrides):
    """A PlanLimits with everything zeroed, overridden per test."""
    base = dict(
        plan="free",
        plan_status="active",
        uploads_per_month=3,
        max_file_size_mb=5,
        mcq_per_doc=15,
        flashcard_per_doc=10,
        fill_blank_per_doc=10,
        chat_messages_per_day=6,
        topic_quizzes_per_month=5,
        can_set_difficulty=False,
        can_usmle_mode=False,
        can_youtube_import=False,
        can_export=False,
        can_send_shared_sets=False,
        streak_freezes_per_month=0,
        streak_restores_per_month=0,
        has_analytics=False,
        has_offline_mode=False,
        has_exam_simulation=False,
    )
    base.update(overrides)
    return plan_enforcement.PlanLimits(**base)


def _load(case, revision_id="rev-test", **kw):
    args = dict(case_id="case-1", slug=case.get("slug", "s"),
                title=case.get("title", "t"),
                department=case.get("department", "surgery"), blueprint=case)
    args.update(kw)
    return library.load_revision(revision_id, **args)


class QuotaTest(unittest.TestCase):
    def test_blocks_a_free_user_at_the_cap(self):
        with self.assertRaises(HTTPException) as ctx:
            plan_enforcement.enforce_clinical_case_quota(
                _limits(clinical_cases_per_month=1, clinical_cases_used=1))
        self.assertEqual(402, ctx.exception.status_code)
        self.assertEqual("clinical_case_limit", ctx.exception.detail["reason"])
        self.assertEqual("standard", ctx.exception.detail["required_plan"])

    def test_the_free_message_reads_naturally_for_a_cap_of_one(self):
        with self.assertRaises(HTTPException) as ctx:
            plan_enforcement.enforce_clinical_case_quota(
                _limits(clinical_cases_per_month=1, clinical_cases_used=1))
        self.assertIn("your free case", ctx.exception.detail["message"])

    def test_allows_a_user_under_the_cap(self):
        plan_enforcement.enforce_clinical_case_quota(
            _limits(clinical_cases_per_month=1, clinical_cases_used=0))

    def test_unlimited_plans_are_never_blocked(self):
        plan_enforcement.enforce_clinical_case_quota(
            _limits(plan="premium", clinical_cases_per_month=-1,
                    clinical_cases_used=9999))

    def test_standard_users_are_pointed_at_premium(self):
        with self.assertRaises(HTTPException) as ctx:
            plan_enforcement.enforce_clinical_case_quota(
                _limits(plan="standard", clinical_cases_per_month=4,
                        clinical_cases_used=4))
        self.assertEqual("premium", ctx.exception.detail["required_plan"])
        self.assertIn("all 4 cases", ctx.exception.detail["message"])

    def test_the_default_limits_match_the_seeded_plan_rows(self):
        # The DB is the source of truth; these are only the pre-migration
        # fallback. They drifting apart is how a paid user gets told they have
        # no cases while the backend would have started one.
        for plan, expected in (("free", 1), ("standard", 4), ("premium", 12)):
            row = plan_enforcement._default_plan_row(plan)
            self.assertEqual(expected, row["clinical_cases_per_month"], msg=plan)


class LoaderTest(unittest.TestCase):
    def setUp(self):
        library.clear_cache()
        self.case = load_seed()

    def tearDown(self):
        library.clear_cache()

    def test_loads_and_derives_everything_once(self):
        loaded = _load(self.case)
        self.assertEqual(91, len(loaded.rubric.items))
        self.assertGreater(loaded.cue_count, 400)
        self.assertGreater(len(loaded.keyterms), 40)

    def test_a_second_load_is_served_from_cache(self):
        first = _load(self.case)
        # A revision is immutable, so a cache hit must not re-read the payload —
        # here proven by handing it an empty blueprint and still getting the
        # real case back.
        second = _load({})
        self.assertIs(first, second)
        self.assertEqual(1, library.cache_size())

    def test_a_different_revision_is_a_different_entry(self):
        _load(self.case, revision_id="rev-1")
        _load(self.case, revision_id="rev-2")
        self.assertEqual(2, library.cache_size())

    def test_the_cache_is_bounded(self):
        for i in range(library._MAX_CACHED_REVISIONS + 5):
            _load(self.case, revision_id=f"rev-{i}")
        self.assertLessEqual(library.cache_size(), library._MAX_CACHED_REVISIONS)

    def test_an_invalid_revision_refuses_to_load(self):
        # The validator and the blueprint version move independently: a rule
        # added after sign-off can invalidate a revision a doctor approved. The
        # correct answer is a clean refusal, not a half-working session.
        broken = copy.deepcopy(self.case)
        del broken["patient"]["biodata"]["tribe"]
        with self.assertRaises(library.BlueprintUnusableError) as ctx:
            _load(broken, revision_id="rev-broken")
        self.assertIn("V9", ctx.exception.rules)

    def test_an_invalid_revision_is_not_cached(self):
        broken = copy.deepcopy(self.case)
        del broken["patient"]["biodata"]["tribe"]
        with self.assertRaises(library.BlueprintUnusableError):
            _load(broken, revision_id="rev-broken")
        self.assertEqual(0, library.cache_size())

    def test_validation_can_be_skipped_for_a_caller_that_already_ran_it(self):
        broken = copy.deepcopy(self.case)
        del broken["patient"]["biodata"]["tribe"]
        loaded = _load(broken, revision_id="rev-skip", validate=False)
        self.assertEqual("acute-appendicitis-01", loaded.slug)


class OpeningTest(unittest.TestCase):
    def setUp(self):
        library.clear_cache()
        self.case = load_seed()

    def tearDown(self):
        library.clear_cache()

    def test_the_opening_is_deterministic_and_model_free(self):
        first = _load(self.case, revision_id="a").opening()
        library.clear_cache()
        second = _load(self.case, revision_id="a").opening()
        self.assertEqual(first, second)

    def test_the_opening_names_the_patient_and_the_setting(self):
        opening = _load(self.case).opening()
        self.assertIn("Chinedu", opening)
        self.assertIn("surgical emergency", opening)

    def test_the_opening_never_hints_at_the_diagnosis(self):
        # It is the very first thing a student reads. Giving the case away here
        # would make everything after it theatre.
        opening = _load(self.case).opening().lower()
        for giveaway in ("appendic", "diagnosis", "appendix", "torsion"):
            self.assertNotIn(giveaway, opening)

    def test_an_authored_opening_wins(self):
        case = copy.deepcopy(self.case)
        case["opening"] = "  The ward is busy. Mr O. is in bed four.  "
        self.assertEqual("The ward is busy. Mr O. is in bed four.",
                         _load(case, revision_id="authored").opening())


class SectionSafetyTest(unittest.TestCase):
    """The loader is the only thing routes touch, so the leaks have to be
    blocked here too, not only in blueprint.py."""

    def setUp(self):
        library.clear_cache()
        self.loaded = _load(load_seed())

    def tearDown(self):
        library.clear_cache()

    def test_no_phase_section_carries_the_truth_block(self):
        for phase in ("biodata", "hpc", "examination", "investigations", "viva"):
            self.assertNotIn("truth", self.loaded.section(phase), msg=phase)

    def test_no_phase_section_carries_the_marking_scheme(self):
        for phase in ("hpc", "examination", "investigations", "viva", "management"):
            rendered = json.dumps(self.loaded.section(phase))
            self.assertNotIn("accept_if", rendered, msg=phase)

    def test_the_judge_view_does_carry_it(self):
        self.assertTrue(all("accept_if" in q for q in self.loaded.judging()["viva"]))

    def test_the_debrief_view_releases_the_diagnosis(self):
        self.assertEqual("Acute appendicitis", self.loaded.debrief()["truth"]["diagnosis"])


if __name__ == "__main__":
    unittest.main()
