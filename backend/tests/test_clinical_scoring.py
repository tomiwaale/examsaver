"""
Deterministic scoring.

The properties worth protecting here are the ones whose failure is silent: a
perfect clerking that cannot reach 100%, an empty session that scores well, a
judge that can fail someone on its own, a penalty that wipes out a good student.
Each of those shipped at some point during the design and was caught by a number
that looked wrong, not by an exception.
"""
import copy
import json
import os
import unittest

from app.services.case_engine import scoring
from app.services.case_engine.blueprint import (
    EARNING_KINDS,
    rubric_index,
    validate_blueprint,
)

SEED_PATH = os.path.join(
    os.path.dirname(__file__), "..", "..", "supabase", "seed", "clinical_cases",
    "acute_appendicitis_01.json",
)


def load_seed() -> dict:
    with open(SEED_PATH, encoding="utf-8") as fh:
        return json.load(fh)


def all_earning(rubric) -> dict:
    return {i["id"]: {"confidence": 0.95} for i in rubric.items.values()
            if i.get("kind") in EARNING_KINDS}


def accept_all(rubric) -> list:
    return [{"item_id": i["id"], "accepted": True} for i in rubric.judged]


class CompositionTest(unittest.TestCase):
    """The bug this module was rewritten to fix."""

    def setUp(self):
        self.case = load_seed()
        self.rubric = rubric_index(self.case)

    def test_a_perfect_clerking_reaches_one_hundred_percent(self):
        # Under a fixed 75/25 coverage/judge split this topped out near 80%
        # because four phases of this case hold only judged items. Nobody could
        # ever score full marks, and nothing raised.
        card = scoring.score_session(
            self.case, all_earning(self.rubric), [], accept_all(self.rubric)
        )
        self.assertEqual(100.0, card.percent)
        self.assertEqual("distinction", card.outcome)

    def test_an_empty_session_scores_zero(self):
        # And this scored 26%, because every judged item was accepted by default
        # for a student who submitted nothing.
        card = scoring.score_session(self.case, {}, [], [])
        self.assertEqual(0.0, card.percent)
        self.assertEqual("fail", card.outcome)

    def test_phase_weights_are_the_only_thing_deciding_what_a_phase_is_worth(self):
        # A student who does every history phase perfectly and nothing else
        # scores exactly the sum of those phases' weights.
        history = ("biodata", "presenting_complaint", "hpc", "systemic_review",
                   "past_history", "drug_history", "family_history", "social_history")
        matched = {k: v for k, v in all_earning(self.rubric).items()
                   if self.rubric.phase_of(k) in history}
        expected = sum(self.rubric.phase_weights[p] for p in history) * 100
        card = scoring.score_session(self.case, matched, [], [])
        self.assertAlmostEqual(expected, card.percent, places=1)

    def test_judge_share_is_derived_not_assumed(self):
        share = scoring.judge_share(self.rubric)
        self.assertAlmostEqual(0.26, share, places=2)
        self.assertLessEqual(share, scoring.MAX_JUDGE_SHARE)

    def test_scoring_is_independent_of_dict_ordering(self):
        matched = all_earning(self.rubric)
        a = scoring.score_session(self.case, matched, [], accept_all(self.rubric))
        b = scoring.score_session(
            self.case, dict(reversed(list(matched.items()))), [],
            list(reversed(accept_all(self.rubric))),
        )
        self.assertEqual(a.percent, b.percent)
        self.assertEqual(a.matched_items, b.matched_items)


class CoverageChannelTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()
        self.rubric = rubric_index(self.case)

    def test_low_confidence_matches_are_not_credited(self):
        matched = {"ask_onset": {"confidence": 0.4}}
        card = scoring.score_session(self.case, matched, [], [])
        self.assertNotIn("ask_onset", card.matched_items)

    def test_confidence_exactly_at_the_threshold_counts(self):
        matched = {"ask_onset": {"confidence": scoring.MIN_CONFIDENCE}}
        card = scoring.score_session(self.case, matched, [], [])
        self.assertIn("ask_onset", card.matched_items)

    def test_a_match_with_no_confidence_is_trusted(self):
        # Deterministic cue matches carry no confidence — they are not guesses.
        card = scoring.score_session(self.case, {"ask_onset": {}}, [], [])
        self.assertIn("ask_onset", card.matched_items)

    def test_unknown_rubric_ids_are_ignored(self):
        card = scoring.score_session(self.case, {"ask_the_moon": {}}, [], [])
        self.assertNotIn("ask_the_moon", card.matched_items)

    def test_bonus_items_do_not_enlarge_the_denominator(self):
        # Everything expected in social history, but not the bonus item.
        social = [i for i in self.rubric.by_phase("social_history")
                  if i["kind"] in EARNING_KINDS and i["kind"] != "bonus"]
        matched = {i["id"]: {} for i in social}
        card = scoring.score_session(self.case, matched, [], [])
        self.assertEqual(100.0, card.per_phase["social_history"].percent * 100)

    def test_a_bonus_compensates_for_a_missed_expected_item(self):
        # Which is what a bonus mark is for.
        social = [i for i in self.rubric.by_phase("social_history")
                  if i["kind"] in EARNING_KINDS]
        matched = {i["id"]: {} for i in social}
        matched.pop("ask_alcohol")            # expected, 1 mark
        card = scoring.score_session(self.case, matched, [], [])
        self.assertEqual(1.0, card.per_phase["social_history"].percent)

    def test_a_bonus_cannot_compensate_for_a_missed_must_ask(self):
        # Otherwise a phase reports 100% while listing a must_ask item as
        # missed, and a student who notices stops trusting the report.
        social = [i for i in self.rubric.by_phase("social_history")
                  if i["kind"] in EARNING_KINDS]
        matched = {i["id"]: {} for i in social}
        matched.pop("ask_who_pays")           # must_ask, 2 marks
        result = card = scoring.score_session(self.case, matched, [], [])
        phase = card.per_phase["social_history"]
        self.assertLess(phase.percent, 1.0)
        self.assertIn("ask_who_pays", phase.missed)

    def test_phase_percent_never_exceeds_one(self):
        card = scoring.score_session(
            self.case, all_earning(self.rubric), [], accept_all(self.rubric)
        )
        for phase, result in card.per_phase.items():
            self.assertLessEqual(result.percent, 1.0, msg=phase)

    def test_missed_items_are_reported_but_bonuses_are_not(self):
        card = scoring.score_session(self.case, {}, [], [])
        self.assertIn("ask_onset", card.missed_items)
        self.assertNotIn("ask_reason_for_delay", card.missed_items)  # bonus


class JudgeChannelTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()
        self.rubric = rubric_index(self.case)
        self.matched = all_earning(self.rubric)

    def test_an_unsubmitted_judged_item_earns_nothing(self):
        card = scoring.score_session(self.case, self.matched, [], [])
        verdict = next(v for v in card.judge_verdicts if v["item_id"] == "management_plan")
        self.assertFalse(verdict["accepted"])
        self.assertFalse(verdict["submitted"])

    def test_a_submitted_item_the_judge_did_not_rule_on_is_accepted(self):
        # The real "silence is not a rejection" case.
        card = scoring.score_session(
            self.case, self.matched, [], [],
            submissions=[i["id"] for i in self.rubric.judged],
        )
        self.assertEqual(100.0, card.percent)

    def test_a_verdict_implies_the_item_was_submitted(self):
        card = scoring.score_session(
            self.case, self.matched, [],
            [{"item_id": "management_plan", "accepted": True}],
        )
        verdict = next(v for v in card.judge_verdicts if v["item_id"] == "management_plan")
        self.assertTrue(verdict["submitted"])
        self.assertTrue(verdict["accepted"])

    def test_the_judge_cannot_reject_more_than_the_floor_allows(self):
        # Four judged items, floor 40% -> at most one rejection stands.
        verdicts = [{"item_id": i["id"], "accepted": False, "confidence": 0.9}
                    for i in self.rubric.judged]
        card = scoring.score_session(self.case, self.matched, [], verdicts)
        upheld = [v for v in card.judge_verdicts if not v["accepted"]]
        self.assertEqual(1, len(upheld))

    def test_the_least_confident_rejections_are_the_ones_reversed(self):
        judged = sorted(i["id"] for i in self.rubric.judged)
        verdicts = [
            {"item_id": judged[0], "accepted": False, "confidence": 0.99},
            {"item_id": judged[1], "accepted": False, "confidence": 0.10},
            {"item_id": judged[2], "accepted": False, "confidence": 0.20},
        ]
        card = scoring.score_session(self.case, self.matched, [], verdicts)
        upheld = [v["item_id"] for v in card.judge_verdicts if not v["accepted"]]
        # Only the most confident rejection survives the floor.
        self.assertEqual([judged[0]], [u for u in upheld if u in judged[:3]])

    def test_a_reversed_rejection_is_marked_floored(self):
        judged = sorted(i["id"] for i in self.rubric.judged)
        verdicts = [{"item_id": j, "accepted": False, "confidence": 0.5} for j in judged]
        card = scoring.score_session(self.case, self.matched, [], verdicts)
        self.assertTrue(any(v["floored"] for v in card.judge_verdicts))

    def test_a_judge_that_rejects_everything_cannot_fail_a_good_student(self):
        verdicts = [{"item_id": i["id"], "accepted": False, "confidence": 0.9}
                    for i in self.rubric.judged]
        card = scoring.score_session(self.case, self.matched, [], verdicts)
        self.assertGreaterEqual(card.percent, 90.0)

    def test_verdicts_for_non_judged_items_are_ignored(self):
        card = scoring.score_session(
            self.case, self.matched, [],
            [{"item_id": "ask_onset", "accepted": False, "confidence": 0.9}],
        )
        self.assertIn("ask_onset", card.matched_items)


class PenaltyTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()
        self.rubric = rubric_index(self.case)
        self.matched = all_earning(self.rubric)
        self.verdicts = accept_all(self.rubric)

    def test_a_penalty_is_deducted(self):
        card = scoring.score_session(
            self.case, self.matched, [{"rubric_id": "request_ct_abdomen"}], self.verdicts
        )
        self.assertLess(card.percent, 100.0)
        self.assertGreater(card.penalty_total, 0)

    def test_penalties_are_deduplicated_by_id(self):
        # Asking for a CT twice is one error.
        once = scoring.score_session(
            self.case, self.matched, [{"rubric_id": "request_ct_abdomen"}], self.verdicts
        )
        twice = scoring.score_session(
            self.case, self.matched,
            [{"rubric_id": "request_ct_abdomen"}, {"rubric_id": "request_ct_abdomen"}],
            self.verdicts,
        )
        self.assertEqual(once.penalty_total, twice.penalty_total)

    def test_a_penalty_is_denominated_in_its_own_phase(self):
        # discharge_patient is 6 of the 8 marks in management, a phase worth 8%.
        card = scoring.score_session(
            self.case, self.matched, [{"rubric_id": "discharge_patient"}], self.verdicts
        )
        self.assertAlmostEqual(6.0, card.penalty_total, places=1)

    def test_penalties_cannot_remove_more_than_the_cap(self):
        every = [{"rubric_id": i["id"]} for i in self.rubric.penalties]
        card = scoring.score_session(self.case, self.matched, every, self.verdicts)
        self.assertLessEqual(
            card.penalty_total, card.raw_score * scoring.MAX_PENALTY_FRACTION + 0.01
        )

    def test_the_cap_is_explained_to_the_student(self):
        # The cap bites for a weak student, not a strong one — which is exactly
        # who it exists to protect. A perfect clerking absorbs every penalty in
        # this case without reaching the ceiling.
        history = ("biodata", "presenting_complaint", "hpc", "systemic_review",
                   "past_history", "drug_history", "family_history", "social_history")
        weak = {k: v for k, v in self.matched.items()
                if self.rubric.phase_of(k) in history}
        every = [{"rubric_id": i["id"]} for i in self.rubric.penalties]
        card = scoring.score_session(self.case, weak, every, [])
        self.assertTrue(any(p["rubric_id"] == "_floor" for p in card.penalty_items))
        self.assertIn("capped", next(
            p["reason"] for p in card.penalty_items if p["rubric_id"] == "_floor"))

    def test_a_strong_student_absorbs_every_penalty_without_the_cap(self):
        every = [{"rubric_id": i["id"]} for i in self.rubric.penalties]
        card = scoring.score_session(self.case, self.matched, every, self.verdicts)
        self.assertFalse(any(p["rubric_id"] == "_floor" for p in card.penalty_items))

    def test_a_weak_student_cannot_go_negative(self):
        every = [{"rubric_id": i["id"]} for i in self.rubric.penalties]
        card = scoring.score_session(self.case, {}, every, [])
        self.assertGreaterEqual(card.final_score, 0.0)
        self.assertEqual(0.0, card.percent)

    def test_non_penalty_ids_are_ignored(self):
        card = scoring.score_session(
            self.case, self.matched, [{"rubric_id": "ask_onset"}], self.verdicts
        )
        self.assertEqual(0.0, card.penalty_total)


class CriticalMissTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()
        self.rubric = rubric_index(self.case)
        self.matched = all_earning(self.rubric)
        self.verdicts = accept_all(self.rubric)

    def test_a_critical_miss_caps_a_distinction_at_borderline(self):
        matched = dict(self.matched)
        matched.pop("exam_scrotum")
        card = scoring.score_session(self.case, matched, [], self.verdicts)
        self.assertGreater(card.percent, scoring.DISTINCTION_MARK * 100)
        self.assertEqual("borderline", card.outcome)
        self.assertEqual(["exam_scrotum"], card.critical_misses)

    def test_a_critical_miss_does_not_change_the_number(self):
        # The score stays honest; the outcome is where "you missed the torsion"
        # belongs.
        matched = dict(self.matched)
        matched.pop("exam_scrotum")
        capped = scoring.score_session(self.case, matched, [], self.verdicts)

        control = copy.deepcopy(self.case)
        control["scoring"]["critical_items"] = []
        uncapped = scoring.score_session(control, matched, [], self.verdicts)

        self.assertEqual(uncapped.percent, capped.percent)
        self.assertEqual("distinction", uncapped.outcome)

    def test_a_critical_miss_does_not_rescue_a_fail(self):
        card = scoring.score_session(self.case, {}, [], [])
        self.assertEqual("fail", card.outcome)


class ReportShapeTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()
        self.rubric = rubric_index(self.case)

    def test_the_card_serialises(self):
        card = scoring.score_session(
            self.case, all_earning(self.rubric), [], accept_all(self.rubric)
        )
        payload = json.loads(json.dumps(card.as_dict()))
        self.assertEqual(scoring.SCORING_VERSION, payload["scoring_version"])
        self.assertIn("hpc", payload["per_phase"])

    def test_every_phase_is_reported_separately(self):
        # "You consistently forget drug history" is worth more to a candidate
        # than one percentage.
        card = scoring.score_session(self.case, {}, [], [])
        self.assertEqual(set(self.rubric.phase_weights), set(card.per_phase))

    def test_a_malformed_blueprint_scores_zero_rather_than_raising(self):
        for bad in ({}, {"scoring": None}, {"scoring": {"items": "nope"}}):
            card = scoring.score_session(bad, {"x": {}}, [{"rubric_id": "y"}], [])
            self.assertEqual(0.0, card.percent)
            self.assertEqual("fail", card.outcome)


class JudgeShareRuleTest(unittest.TestCase):
    """Rule V47 — the ceiling is enforced at authoring time, not by the scorer."""

    def setUp(self):
        self.case = load_seed()

    def test_the_seed_case_is_under_the_ceiling(self):
        self.assertTrue(validate_blueprint(self.case).ok)

    def test_a_case_leaning_on_judgement_is_rejected(self):
        # Strip the coverage items out of examination, leaving its 16% to a
        # judged item — pushing the case over the ceiling.
        items = [i for i in self.case["scoring"]["items"] if i["phase"] != "examination"]
        items.append({
            "id": "exam_overall", "phase": "examination", "kind": "judged",
            "weight": 10, "label": "Examined the patient",
            "accept_if": ["examined the abdomen"],
        })
        self.case["scoring"]["items"] = items
        self.case["scoring"]["critical_items"] = ["ask_pain_shift"]
        result = validate_blueprint(self.case)
        self.assertIn("V47", {e.rule for e in result.errors})

    def test_the_error_says_what_to_do_about_it(self):
        items = [i for i in self.case["scoring"]["items"] if i["phase"] != "examination"]
        items.append({
            "id": "exam_overall", "phase": "examination", "kind": "judged",
            "weight": 10, "label": "Examined the patient",
            "accept_if": ["examined the abdomen"],
        })
        self.case["scoring"]["items"] = items
        self.case["scoring"]["critical_items"] = ["ask_pain_shift"]
        issue = next(e for e in validate_blueprint(self.case).errors if e.rule == "V47")
        self.assertIn("ceiling", issue.message)
        self.assertIn("judged free text", issue.message)


if __name__ == "__main__":
    unittest.main()
