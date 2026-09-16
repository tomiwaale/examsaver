"""
The consultant.

Two things are load-bearing and neither involves the model: question selection
is deterministic, and the marking scheme must not reach a surface that streams
straight to the student.
"""
import json
import os
import unittest

from app.services.case_engine import consultant as K
from app.services.case_engine.blueprint import rubric_index, section_for_phase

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
        return text, 30
    return fake


async def chat_that_fails(prompt, action_type, **kwargs):
    raise RuntimeError("model unavailable")


class PlanTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()
        self.rubric = rubric_index(self.case)

    def all_must_ask(self):
        return {i["id"]: {"confidence": 0.9} for i in self.rubric.items.values()
                if i.get("kind") == "must_ask"}

    def test_gaps_come_first(self):
        matched = self.all_must_ask()
        del matched["exam_scrotum"]
        plan = K.plan_questions(self.case, self.rubric, matched)
        self.assertEqual("gap", plan[0].kind)
        self.assertEqual("exam_scrotum", plan[0].rubric_id)

    def test_the_heaviest_gap_is_asked_first(self):
        # The mark a student lost is what they most need to be asked about.
        plan = K.plan_questions(self.case, self.rubric, {})
        weights = [self.rubric.weight(q.rubric_id) for q in plan if q.kind == "gap"]
        self.assertEqual(weights, sorted(weights, reverse=True))

    def test_gaps_are_capped(self):
        # A viva made entirely of omissions is a telling-off, not an exam.
        plan = K.plan_questions(self.case, self.rubric, {})
        self.assertLessEqual(sum(1 for q in plan if q.kind == "gap"), K.MAX_GAP_QUESTIONS)

    def test_a_perfect_clerking_gets_no_gap_questions(self):
        plan = K.plan_questions(self.case, self.rubric, self.all_must_ask())
        self.assertTrue(all(q.kind == "bank" for q in plan))

    def test_the_bank_fills_the_rest_in_document_order(self):
        plan = K.plan_questions(self.case, self.rubric, self.all_must_ask())
        authored = [q["id"] for q in self.case["viva"]]
        self.assertEqual(authored[:len(plan)], [q.id for q in plan])

    def test_selection_is_deterministic(self):
        matched = self.all_must_ask()
        del matched["exam_scrotum"]
        first = [q.id for q in K.plan_questions(self.case, self.rubric, matched)]
        for _ in range(5):
            self.assertEqual(
                first, [q.id for q in K.plan_questions(self.case, self.rubric, matched)])

    def test_the_plan_is_capped(self):
        self.assertLessEqual(len(K.plan_questions(self.case, self.rubric, {}, limit=4)), 4)

    def test_judged_phases_never_become_gap_questions(self):
        # "You did not give a management plan" is the judge's business, not a
        # coverage gap.
        plan = K.plan_questions(self.case, self.rubric, {})
        for q in plan:
            if q.kind == "gap":
                self.assertNotIn(self.rubric.phase_of(q.rubric_id),
                                 ("summary", "differential", "management", "viva"))

    def test_gap_wording_is_grammatical_with_past_tense_labels(self):
        # Rubric labels are past tense ("Examined the scrotum"), so folding them
        # into "You did not {label}" produced "You did not examined". This
        # wording is what a student reads whenever the model is unavailable.
        plan = K.plan_questions(self.case, self.rubric, {})
        for q in plan:
            if q.kind == "gap":
                self.assertNotIn("did not examined", q.question)
                self.assertNotIn("did not asked", q.question)
                self.assertTrue(q.question.endswith("?"))


class SystemPromptTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()
        self.rubric = rubric_index(self.case)
        self.section = section_for_phase(self.case, "viva")

    def build(self, matched):
        return K.build_system(self.section, self.rubric, matched)

    def test_the_marking_scheme_never_reaches_the_consultant(self):
        # It streams straight to the student, so a model that can see what earns
        # the mark can hand it over.
        prompt = self.build({})
        for forbidden in ("accept_if", "reject_if"):
            self.assertNotIn(forbidden, prompt)

    def test_it_knows_what_the_student_missed(self):
        # The thing no other feature in the app can do.
        prompt = self.build({})
        self.assertIn("did NOT cover", prompt)
        self.assertIn("Examined the scrotum and testes", prompt)

    def test_it_knows_what_the_student_covered(self):
        matched = {i["id"]: {} for i in self.rubric.items.values()
                   if i.get("kind") == "must_ask"}
        self.assertIn("They covered", self.build(matched))

    def test_it_is_told_not_to_reveal_the_score(self):
        self.assertIn("Never tell the student their score", self.build({}))

    def test_a_session_with_no_clerking_is_flagged_as_such(self):
        # Not the same as a bad clerking: this student should be sent back, not
        # quizzed on their omissions.
        self.assertIn("have not clerked", self.build({}))

    def test_a_clerked_session_is_not_flagged_that_way(self):
        matched = {i["id"]: {} for i in self.rubric.items.values()
                   if i.get("kind") == "must_ask"}
        self.assertNotIn("have not clerked", self.build(matched))

    def test_missed_items_are_ordered_by_weight_not_alphabetically(self):
        # Sorting labels alphabetically and cutting at a limit is silently
        # biased: every "Asked..." sorts before every "Examined...", so the
        # consultant never learned about a missed examination — including the
        # scrotal exam, the one omission this case exists to punish.
        prompt = self.build({})
        self.assertIn("Examined the scrotum and testes", prompt)


class VoiceTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.case = load_seed()
        self.rubric = rubric_index(self.case)
        self.q = K.plan_questions(self.case, self.rubric, {})[0]
        self.system = K.build_system(section_for_phase(self.case, "viva"), self.rubric, {})

    async def test_the_model_voices_the_question(self):
        text = await K.ask(self.q, self.system,
                           chat=chat_returning("So — why did you not look at his scrotum?"))
        self.assertIn("scrotum", text)

    async def test_an_unavailable_model_falls_back_to_the_authored_wording(self):
        text = await K.ask(self.q, self.system, chat=chat_that_fails)
        self.assertEqual(self.q.question, text)

    async def test_an_empty_reply_falls_back(self):
        text = await K.ask(self.q, self.system, chat=chat_returning("   "))
        self.assertEqual(self.q.question, text)

    async def test_an_over_long_question_is_trimmed_at_a_sentence(self):
        long = "This is a sentence. " * 80
        text = await K.ask(self.q, self.system, chat=chat_returning(long))
        self.assertLessEqual(len(text), K.MAX_REPLY_CHARS)
        self.assertTrue(text.endswith(".") or text.endswith("…"))

    async def test_reacting_is_a_separate_call_from_asking(self):
        # One call that both reacts and asks would let the model choose the next
        # question, and selection is deterministic on purpose.
        captured = {}
        await K.react("It is appendicitis.", self.q, self.system,
                      chat=chat_returning("Good.", captured))
        self.assertIn("Do not ask the next question", captured["prompt"])

    async def test_a_failed_reaction_is_not_fatal(self):
        # Losing a sentence of prose costs nothing; the answer is already
        # persisted and will be judged whatever happens here.
        self.assertEqual("", await K.react("something", self.q, self.system,
                                           chat=chat_that_fails))

    async def test_it_is_logged_under_the_right_action(self):
        captured = {}
        await K.ask(self.q, self.system, chat=chat_returning("ok", captured))
        self.assertEqual(K.ACTION_TYPE, captured["action_type"])


if __name__ == "__main__":
    unittest.main()
