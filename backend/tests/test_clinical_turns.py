"""
The shared turn.

Both the HTTP endpoint and the LiveKit voice worker call `take_turn`. Two
implementations would drift, and one of them decides marks — so these tests
guard the single implementation rather than either caller.
"""
import json
import os
import unittest

from app.services.case_engine import turns
from app.services.case_engine.library import clear_cache, load_revision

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
            capture.setdefault("calls", []).append(action_type)
        return text, 10
    return fake


async def chat_that_fails(prompt, action_type, **kwargs):
    raise RuntimeError("model unavailable")


class TurnTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        clear_cache()
        case = load_seed()
        self.loaded = load_revision(
            "rev-turns", case_id="c1", slug=case["slug"], title=case["title"],
            department=case["department"], blueprint=case)
        self.matched, self.penalties = {}, []

    def tearDown(self):
        clear_cache()

    async def turn(self, utterance, chat=None, **kw):
        return await turns.take_turn(
            utterance, self.loaded, kw.pop("phase", "hpc"),
            self.matched, self.penalties,
            chat=chat or chat_returning("unused"), **kw)

    async def test_a_cue_match_credits_and_answers_from_authored_text(self):
        captured = {}
        out = await self.turn("did the pain move at all", chat_returning("x", captured))
        self.assertEqual("cue", out.match_source)
        self.assertIn("ask_pain_shift", self.matched)
        self.assertEqual("verbatim", out.reply.source)
        # The common path costs nothing: no classifier, no renderer.
        self.assertEqual([], captured.get("calls", []))

    async def test_evidence_is_kept_so_a_mark_can_be_checked(self):
        await self.turn("did the pain move at all")
        self.assertIn("pain move", self.matched["ask_pain_shift"]["evidence"])

    async def test_a_better_match_replaces_a_weaker_one(self):
        self.matched["ask_pain_shift"] = {"confidence": 0.2, "evidence": "old"}
        await self.turn("did the pain move at all")
        self.assertGreater(self.matched["ask_pain_shift"]["confidence"], 0.2)

    async def test_a_weaker_restatement_does_not_downgrade_a_credit(self):
        self.matched["ask_pain_shift"] = {"confidence": 0.99, "evidence": "strong"}
        await self.turn("did the pain move at all")
        self.assertEqual(0.99, self.matched["ask_pain_shift"]["confidence"])

    async def test_a_wasteful_request_becomes_a_penalty_not_a_credit(self):
        await self.turn("I would like a c t scan of the abdomen", phase="investigations")
        self.assertEqual(["request_ct_abdomen"],
                         [p["rubric_id"] for p in self.penalties])
        self.assertNotIn("request_ct_abdomen", self.matched)

    async def test_a_penalty_is_recorded_once_however_often_it_is_asked(self):
        for _ in range(3):
            await self.turn("I would like a c t scan of the abdomen",
                            phase="investigations")
        self.assertEqual(1, len(self.penalties))

    async def test_an_unmatched_turn_falls_through_to_the_classifier(self):
        captured = {}
        out = await self.turn("is there anything that sets it off",
                              chat_returning('{"items": []}', captured))
        self.assertIn("case_classify", captured.get("calls", []))
        self.assertEqual("none", out.match_source)

    async def test_a_cue_match_never_reaches_the_classifier(self):
        # Cues carry the traffic; the classifier is the fallback, not the
        # default. If that inverts, the cost model stops holding.
        captured = {}
        await self.turn("how old are you", chat_returning("x", captured),
                        phase="biodata")
        self.assertNotIn("case_classify", captured.get("calls", []))

    async def test_credit_survives_a_dead_model(self):
        # The whole ordering argument: a model that fails loses prose, never
        # credit.
        out = await self.turn("did the pain move at all", chat_that_fails)
        self.assertIn("ask_pain_shift", self.matched)
        self.assertTrue(out.reply.text)

    async def test_the_breaker_stops_the_renderer_calling_a_model(self):
        captured = {}
        out = await self.turn(
            "how is your appetite and have you been vomiting",
            chat_returning("something", captured),
            llm_calls_used=turns.MAX_LLM_CALLS_PER_SESSION)
        self.assertEqual("verbatim", out.reply.source)
        self.assertEqual([], captured.get("calls", []))

    async def test_phase_scoping_is_off_by_default(self):
        # A student may legitimately go back to the history while examining.
        out = await self.turn("let me check for pallor")
        self.assertTrue(out.matched)

    async def test_phase_scoping_narrows_when_asked(self):
        out = await self.turn("let me check for pallor", scope_to_phase=True)
        self.assertEqual([], out.matched)

    async def test_matching_is_additive_across_turns(self):
        await self.turn("how old are you", phase="biodata")
        await self.turn("what is your occupation", phase="biodata")
        self.assertEqual({"ask_age", "ask_occupation"}, set(self.matched))


class BreakerTest(unittest.TestCase):
    def test_the_breaker_trips_at_the_cap(self):
        self.assertFalse(turns.breaker_tripped(turns.MAX_TURNS_PER_SESSION - 1))
        self.assertTrue(turns.breaker_tripped(turns.MAX_TURNS_PER_SESSION))

    def test_it_advances_toward_the_viva_rather_than_refusing(self):
        # Cost stops climbing and the student is still marked on what they did.
        self.assertEqual("presentation", turns.next_phase_after_breaker("hpc"))
        self.assertEqual("viva", turns.next_phase_after_breaker("presentation"))

    def test_the_breaker_line_is_authored(self):
        self.assertIn("consultant is waiting", turns.BREAKER_LINE)


if __name__ == "__main__":
    unittest.main()
