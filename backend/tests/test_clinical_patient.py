"""
The patient renderer and the utterance classifier.

Both call a model, so both are tested with a fake `chat` — the house pattern
from `test_ai_generator.py`, including the `(payload, tokens)` tuple the real
`_chat` returns. The assertions are as much about what reaches the PROMPT as
about what comes back: a rule that never made it into the prompt is not a rule.
"""
import json
import os
import unittest

from app.services.case_engine import classifier as C
from app.services.case_engine import patient as P
from app.services.case_engine.blueprint import iter_content, rubric_index
from app.services.case_engine.lexicon import build_lexicon
from app.services.case_engine.matcher import compile_matcher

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
        return text, 42
    return fake


async def chat_that_fails(prompt, action_type, **kwargs):
    raise RuntimeError("model unavailable")


class PatientRenderTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.case = load_seed()
        self.content = {e["id"]: e for _p, e in iter_content(self.case) if e.get("id")}
        self.matcher = compile_matcher(self.case)
        self.lex = build_lexicon(self.case, "hpc")
        self.persona = self.case["patient"]["persona"]

    async def render(self, utterance, chat, **kw):
        return await P.render(
            utterance, self.matcher.match(utterance), self.content,
            self.persona, self.lex, chat=chat, **kw)

    async def test_one_fact_is_returned_verbatim_with_no_model_call(self):
        # The commonest path by design: the words already exist and their audio
        # was generated at publish time.
        called = {}
        reply = await self.render("did the pain move at all",
                                  chat_returning("should not be used", called))
        self.assertEqual("verbatim", reply.source)
        self.assertEqual({}, called)
        self.assertEqual(self.content["hpc_shift"]["patient_says"], reply.text)

    async def test_several_facts_go_through_the_model(self):
        reply = await self.render(
            "how is your appetite and have you been vomiting",
            chat_returning("I have no appetite, and I threw up twice yesterday."))
        self.assertEqual("model", reply.source)

    async def test_a_leaked_reply_falls_back_to_authored_text(self):
        reply = await self.render(
            "how is your appetite and have you been vomiting",
            chat_returning("I vomited nine times and they gave me 2 g of something."))
        self.assertEqual("template", reply.source)
        self.assertTrue(reply.leaked)
        self.assertEqual({"number", "dose"}, set(reply.leak_kinds))

    async def test_a_reply_naming_the_diagnosis_falls_back(self):
        reply = await self.render(
            "how is your appetite and have you been vomiting",
            chat_returning("They told me it is appendicitis."))
        self.assertEqual("template", reply.source)
        self.assertIn("diagnosis", reply.leak_kinds)

    async def test_a_leak_is_never_retried(self):
        # A retry is another sample from the same distribution and another
        # chance to leak, at twice the cost, when the safe answer is in hand.
        calls = []

        async def counting(prompt, action_type, **kwargs):
            calls.append(1)
            return "I vomited nine times.", 10

        await self.render("how is your appetite and have you been vomiting", counting)
        self.assertEqual(1, len(calls))

    async def test_an_over_long_reply_falls_back(self):
        reply = await self.render(
            "how is your appetite and have you been vomiting",
            chat_returning("Well doctor, " + "let me tell you everything. " * 30))
        self.assertEqual("template", reply.source)

    async def test_an_unavailable_model_falls_back_rather_than_raising(self):
        reply = await self.render(
            "how is your appetite and have you been vomiting", chat_that_fails)
        self.assertEqual("template", reply.source)
        self.assertTrue(reply.text)

    async def test_an_examination_finding_is_read_back_verbatim(self):
        called = {}
        reply = await self.render("let me check for pallor",
                                  chat_returning("nope", called))
        self.assertEqual("verbatim", reply.source)
        self.assertEqual("examiner", reply.who)
        self.assertEqual({}, called)

    async def test_an_investigation_result_is_read_back_verbatim(self):
        reply = await self.render("can I have a full blood count",
                                  chat_returning("nope"))
        self.assertEqual("verbatim", reply.source)
        self.assertIn("14.2", reply.text)

    async def test_nothing_matched_gives_an_authored_non_answer(self):
        called = {}
        reply = await self.render("what is the capital of france",
                                  chat_returning("Paris!", called))
        self.assertEqual("fallback", reply.source)
        self.assertEqual(P.UNKNOWN_REPLY, reply.text)
        self.assertEqual({}, called, "no model call when there are no facts")

    async def test_the_breaker_forces_the_verbatim_path(self):
        reply = await self.render(
            "how is your appetite and have you been vomiting",
            chat_returning("something"), allow_model=False)
        self.assertEqual("verbatim", reply.source)


class PatientPromptTest(unittest.IsolatedAsyncioTestCase):
    """What actually reaches the model."""

    def setUp(self):
        self.case = load_seed()
        self.content = {e["id"]: e for _p, e in iter_content(self.case) if e.get("id")}
        self.matcher = compile_matcher(self.case)
        self.lex = build_lexicon(self.case, "hpc")

    async def prompt_for(self, utterance):
        captured = {}
        await P.render(utterance, self.matcher.match(utterance), self.content,
                       self.case["patient"]["persona"], self.lex,
                       chat=chat_returning("ok", captured))
        return captured

    async def test_only_the_matched_facts_reach_the_prompt(self):
        # A model that can see the next question's answer will offer it, and the
        # student is marked on what they elicited.
        captured = await self.prompt_for("how is your appetite and have you been vomiting")
        prompt = captured["prompt"]
        self.assertIn("appetite", prompt.lower())
        self.assertNotIn("genotype", prompt.lower())
        self.assertNotIn("Rovsing", prompt)

    async def test_the_diagnosis_never_reaches_the_prompt(self):
        captured = await self.prompt_for("how is your appetite and have you been vomiting")
        self.assertNotIn("appendic", captured["prompt"].lower())

    async def test_the_anti_invention_rules_reach_the_prompt(self):
        prompt = (await self.prompt_for(
            "how is your appetite and have you been vomiting"))["prompt"]
        self.assertIn("Never invent", prompt)
        self.assertIn("Never name a diagnosis", prompt)

    async def test_the_persona_reaches_the_prompt(self):
        prompt = (await self.prompt_for(
            "how is your appetite and have you been vomiting"))["prompt"]
        self.assertIn("Nigerian English", prompt)

    async def test_it_is_logged_under_the_right_action(self):
        captured = await self.prompt_for("how is your appetite and have you been vomiting")
        self.assertEqual(P.ACTION_TYPE, captured["action_type"])


class ClassifierParseTest(unittest.TestCase):
    """The four gates, none of which need a model to test."""

    def setUp(self):
        self.rubric = rubric_index(load_seed())
        self.allowed = set(self.rubric.ids_for_phase("drug_history"))

    def parse(self, rows, utterance="are you allergic to any drug"):
        return C.parse(json.dumps({"items": rows}), self.allowed, utterance)

    def test_a_good_row_is_credited(self):
        out = self.parse([{"id": "ask_allergies", "evidence": "allergic to any drug",
                           "confidence": 0.9}])
        self.assertEqual(["ask_allergies"], [c.item_id for c in out])

    def test_an_id_outside_the_enum_is_dropped(self):
        # Re-checked in Python because the schema's enum is advisory on some
        # model versions.
        self.assertEqual([], self.parse([
            {"id": "ask_pain_shift", "evidence": "allergic to any drug", "confidence": 0.9}]))

    def test_an_invented_id_is_dropped(self):
        self.assertEqual([], self.parse([
            {"id": "ask_the_moon", "evidence": "allergic to any drug", "confidence": 0.9}]))

    def test_evidence_that_is_not_in_the_utterance_is_dropped(self):
        # The gate that kills a confabulated match specifically.
        self.assertEqual([], self.parse([
            {"id": "ask_allergies", "evidence": "do you have any allergies at all",
             "confidence": 0.99}]))

    def test_evidence_too_short_to_be_evidence_is_dropped(self):
        self.assertEqual([], self.parse([
            {"id": "ask_allergies", "evidence": "to", "confidence": 0.99}]))

    def test_low_confidence_is_dropped(self):
        self.assertEqual([], self.parse([
            {"id": "ask_allergies", "evidence": "allergic to any drug", "confidence": 0.4}]))

    def test_results_are_capped(self):
        rows = [{"id": i, "evidence": "allergic to any drug", "confidence": 0.9}
                for i in self.allowed]
        self.assertLessEqual(len(self.parse(rows)), C.MAX_ITEMS)

    def test_duplicates_collapse(self):
        rows = [{"id": "ask_allergies", "evidence": "allergic to any drug",
                 "confidence": 0.9}] * 3
        self.assertEqual(1, len(self.parse(rows)))

    def test_malformed_json_is_not_an_error(self):
        self.assertEqual([], C.parse("not json at all", self.allowed, "x"))
        self.assertEqual([], C.parse('{"items": "nope"}', self.allowed, "x"))
        self.assertEqual([], C.parse(None, self.allowed, "x"))

    def test_evidence_matching_ignores_case_and_punctuation(self):
        out = C.parse(json.dumps({"items": [
            {"id": "ask_allergies", "evidence": "Allergic, to any DRUG!",
             "confidence": 0.8}]}), self.allowed, "are you allergic to any drug")
        self.assertEqual(1, len(out))


class ClassifierPromptTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.rubric = rubric_index(load_seed())

    def test_the_prompt_carries_no_weights_or_kinds(self):
        # A model that can see one item is worth four marks and its neighbour
        # one will reach for the four, invisibly.
        prompt = C.build_prompt(self.rubric, "hpc", "did the pain move")
        for forbidden in ("mark", "weight", "must_ask", "critical", "penalty"):
            self.assertNotIn(forbidden, prompt)

    def test_the_schema_enum_is_scoped_to_the_phase(self):
        ids = list(self.rubric.ids_for_phase("drug_history"))
        schema = C.response_schema(ids)
        self.assertEqual(ids, schema.properties["items"].items.properties["id"].enum)

    async def test_a_failing_model_returns_nothing_rather_than_raising(self):
        out = await C.classify("anything", self.rubric, "hpc", chat=chat_that_fails)
        self.assertEqual([], out)

    async def test_a_phase_with_no_matchable_items_skips_the_call(self):
        called = {}
        out = await C.classify("anything", self.rubric, "summary",
                               chat=chat_returning("{}", called))
        self.assertEqual([], out)
        self.assertEqual({}, called)

    async def test_it_is_logged_under_the_right_action(self):
        captured = {}
        await C.classify("did the pain move", self.rubric, "hpc",
                         chat=chat_returning('{"items": []}', captured))
        self.assertEqual(C.ACTION_TYPE, captured["action_type"])
        self.assertEqual(0.0, captured["temperature"])


if __name__ == "__main__":
    unittest.main()
