"""
The judge.

It rules, it does not score. The tests protect that boundary and the direction
it fails in: an uncertain marker must be generous, because a student wrongly
marked down never finds out.
"""
import json
import os
import unittest

from app.services.case_engine import judge as J
from app.services.case_engine.blueprint import judging_section

SEED_PATH = os.path.join(
    os.path.dirname(__file__), "..", "..", "supabase", "seed", "clinical_cases",
    "acute_appendicitis_01.json",
)


def load_seed():
    with open(SEED_PATH, encoding="utf-8") as fh:
        return json.load(fh)


def chat_returning(text, capture=None):
    async def fake(prompt, action_type, **kwargs):
        if capture is not None:
            capture["prompt"] = prompt
            capture["action_type"] = action_type
            capture.update(kwargs)
        return text, 100
    return fake


async def chat_that_fails(prompt, action_type, **kwargs):
    raise RuntimeError("model unavailable")


class ParseTest(unittest.TestCase):
    ALLOWED = {"summary_quality", "management_plan"}

    def parse(self, rows):
        return J.parse(json.dumps({"verdicts": rows}), self.ALLOWED)

    def test_a_clean_verdict_survives(self):
        out = self.parse([{"id": "summary_quality", "accepted": True,
                           "confidence": 0.9, "reason": "Good summary."}])
        self.assertEqual(1, len(out))
        self.assertTrue(out[0].accepted)

    def test_an_id_outside_the_set_is_dropped(self):
        self.assertEqual([], self.parse([
            {"id": "viva_performance", "accepted": False, "confidence": 0.9, "reason": "x"}]))

    def test_a_non_boolean_verdict_is_dropped(self):
        self.assertEqual([], self.parse([
            {"id": "summary_quality", "accepted": "yes", "confidence": 0.9, "reason": "x"}]))

    def test_an_unsure_rejection_becomes_an_accept(self):
        # A student wrongly marked down never finds out. The reason still
        # reaches the report, so the feedback survives the reversal.
        out = self.parse([{"id": "summary_quality", "accepted": False,
                           "confidence": 0.2, "reason": "Could not tell."}])
        self.assertTrue(out[0].accepted)
        self.assertIn("Could not tell", out[0].reason)

    def test_a_confident_rejection_stands(self):
        out = self.parse([{"id": "summary_quality", "accepted": False,
                           "confidence": 0.95, "reason": "No duration given."}])
        self.assertFalse(out[0].accepted)

    def test_duplicates_collapse(self):
        rows = [{"id": "summary_quality", "accepted": True, "confidence": 0.9,
                 "reason": "ok"}] * 3
        self.assertEqual(1, len(self.parse(rows)))

    def test_unparseable_output_yields_no_verdicts_rather_than_rejections(self):
        # Silence is an accept downstream, so a broken judge is generous.
        for payload in ("not json", '{"verdicts": "nope"}', None):
            self.assertEqual([], J.parse(payload, self.ALLOWED))

    def test_confidence_is_clamped(self):
        out = self.parse([{"id": "summary_quality", "accepted": True,
                           "confidence": 9.0, "reason": "x"}])
        self.assertEqual(1.0, out[0].confidence)


class PromptTest(unittest.TestCase):
    def setUp(self):
        self.items = judging_section(load_seed())["judged_items"]

    def test_the_scheme_reaches_the_prompt(self):
        prompt = J.build_prompt(self.items[:1], {"summary_quality": "Mr AB, 22."})
        self.assertIn("states age and sex", prompt)
        self.assertIn("omits the duration", prompt)

    def test_no_numeric_weight_reaches_the_prompt(self):
        prompt = J.build_prompt(self.items, {i["id"]: "answer" for i in self.items})
        for item in self.items:
            self.assertNotIn(f'"weight": {item.get("weight")}', prompt)
        self.assertNotIn("penalty_weight", prompt)
        self.assertNotIn("phase_weights", prompt)

    def test_it_asks_for_a_match_not_a_judgement(self):
        # The entire safety argument: "did they say something like this" is a
        # reading question a model is good at; "was this good" is a clinical
        # judgement it is not.
        prompt = J.build_prompt(self.items[:1], {"summary_quality": "x"})
        self.assertIn("You are NOT judging whether it was a good answer", prompt)

    def test_the_reason_is_addressed_to_the_student(self):
        self.assertIn("They will read it.",
                      J.build_prompt(self.items[:1], {"summary_quality": "x"}))


class CallTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.items = judging_section(load_seed())["judged_items"]

    async def test_unanswered_items_are_not_sent(self):
        captured = {}
        await J.judge(self.items, {"summary_quality": "Mr AB is 22."},
                      chat=chat_returning('{"verdicts": []}', captured))
        prompt = captured["prompt"]
        self.assertIn("summary_quality", prompt)
        self.assertNotIn("management_plan", prompt)

    async def test_nothing_submitted_means_no_call_at_all(self):
        captured = {}
        out = await J.judge(self.items, {}, chat=chat_returning("{}", captured))
        self.assertEqual([], out)
        self.assertEqual({}, captured)

    async def test_blank_answers_are_not_submissions(self):
        captured = {}
        await J.judge(self.items, {"summary_quality": "   "},
                      chat=chat_returning("{}", captured))
        self.assertEqual({}, captured)

    async def test_a_failing_model_costs_verdicts_not_the_session(self):
        self.assertEqual([], await J.judge(
            self.items, {"summary_quality": "Mr AB is 22."}, chat=chat_that_fails))

    async def test_the_enum_is_scoped_to_what_was_answered(self):
        captured = {}
        await J.judge(self.items, {"summary_quality": "Mr AB is 22."},
                      chat=chat_returning('{"verdicts": []}', captured))
        schema = captured["response_schema"]
        self.assertEqual(["summary_quality"],
                         schema.properties["verdicts"].items.properties["id"].enum)

    async def test_it_is_logged_under_the_right_action_at_zero_temperature(self):
        captured = {}
        await J.judge(self.items, {"summary_quality": "x"},
                      chat=chat_returning('{"verdicts": []}', captured))
        self.assertEqual(J.ACTION_TYPE, captured["action_type"])
        self.assertEqual(0.0, captured["temperature"])


class EndToEndTest(unittest.IsolatedAsyncioTestCase):
    """Verdicts through the scorer, which is the only thing that makes marks."""

    async def test_verdicts_move_the_score_and_nothing_else_does(self):
        from app.services.case_engine import scoring
        case = load_seed()
        items = judging_section(case)["judged_items"]
        answers = {i["id"]: "an answer" for i in items}

        accepted = await J.judge(items, answers, chat=chat_returning(json.dumps(
            {"verdicts": [{"id": i["id"], "accepted": True, "confidence": 0.9,
                           "reason": "ok"} for i in items]})))
        rejected = await J.judge(items, answers, chat=chat_returning(json.dumps(
            {"verdicts": [{"id": i["id"], "accepted": False, "confidence": 0.95,
                           "reason": "no"} for i in items]})))

        submitted = list(answers)
        high = scoring.score_session(case, {}, [], [v.as_dict() for v in accepted],
                                     submissions=submitted)
        low = scoring.score_session(case, {}, [], [v.as_dict() for v in rejected],
                                    submissions=submitted)
        self.assertGreater(high.percent, low.percent)
        # And the floor still holds: a judge rejecting everything cannot zero it.
        self.assertGreater(low.percent, 0.0)


if __name__ == "__main__":
    unittest.main()
