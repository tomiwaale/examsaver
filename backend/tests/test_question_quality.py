import unittest
from collections import Counter

from app.services.ai_generator import quality


SOURCE = (
    "The mitochondrion generates ATP through oxidative phosphorylation. "
    "The electron transport chain pumps protons across the inner membrane, "
    "creating a gradient that ATP synthase uses to phosphorylate ADP."
)


def mcq(**overrides):
    """A question that passes every check, so each test varies exactly one thing."""
    base = {
        "question": "Which process directly phosphorylates ADP in the mitochondrion?",
        "options": [
            "Oxidative phosphorylation by ATP synthase",
            "Proton pumping by complex I",
            "Substrate-level phosphorylation in glycolysis",
            "Electron transfer to ubiquinone",
        ],
        "correct_index": 0,
        "explanation": "ATP synthase uses the proton gradient to phosphorylate ADP.",
        "reference": "ATP synthase uses the proton gradient to phosphorylate ADP.",
    }
    base.update(overrides)
    return base


class ValidateMCQTests(unittest.TestCase):
    def assert_rejected(self, question, reason):
        kept, rejected = quality.validate_mcqs([question], source_text=SOURCE)
        self.assertEqual(kept, [], f"expected rejection for {reason}")
        self.assertEqual(rejected[reason], 1, f"expected reason {reason}, got {dict(rejected)}")

    def test_a_well_formed_grounded_question_survives(self):
        kept, rejected = quality.validate_mcqs([mcq()], source_text=SOURCE)
        self.assertEqual(len(kept), 1)
        self.assertEqual(rejected, Counter())

    def test_rejects_wrong_option_count(self):
        self.assert_rejected(
            mcq(options=["Only three", "Options here", "Not four"]),
            "shape",
        )

    def test_rejects_out_of_range_correct_index(self):
        self.assert_rejected(mcq(correct_index=7), "shape")

    def test_rejects_missing_explanation(self):
        self.assert_rejected(mcq(explanation="  "), "shape")

    def test_rejects_duplicate_options(self):
        options = mcq()["options"]
        options[2] = options[0].upper()
        self.assert_rejected(mcq(options=options), "duplicate_options")

    def test_rejects_all_of_the_above(self):
        options = mcq()["options"]
        options[3] = "All of the above"
        self.assert_rejected(mcq(options=options), "banned_option")

    def test_rejects_both_a_and_b(self):
        options = mcq()["options"]
        options[3] = "Both A and B"
        self.assert_rejected(mcq(options=options), "banned_option")

    def test_rejects_which_of_the_following_is_true_stem(self):
        self.assert_rejected(
            mcq(question="Which of the following is true of the mitochondrion?"),
            "lazy_stem",
        )

    def test_rejects_according_to_the_text_stem(self):
        self.assert_rejected(
            mcq(question="According to the text, what does ATP synthase do?"),
            "lazy_stem",
        )

    def test_rejects_conspicuously_long_correct_answer(self):
        self.assert_rejected(
            mcq(
                options=[
                    "Oxidative phosphorylation carried out by ATP synthase using the "
                    "proton motive force generated across the inner membrane",
                    "Glycolysis",
                    "Fermentation",
                    "Beta oxidation",
                ],
                correct_index=0,
            ),
            "length_giveaway",
        )

    def test_rejects_a_filler_distractor_far_shorter_than_its_peers(self):
        self.assert_rejected(
            mcq(
                options=[
                    "Oxidative phosphorylation by ATP synthase",
                    "Proton pumping by complex I",
                    "Substrate-level phosphorylation in glycolysis",
                    "None",
                ]
            ),
            "asymmetric_options",
        )

    def test_rejects_a_reference_absent_from_the_source(self):
        self.assert_rejected(
            mcq(reference="The Golgi apparatus packages proteins into secretory vesicles."),
            "ungrounded",
        )

    def test_rejects_a_missing_reference(self):
        question = mcq()
        question.pop("reference")
        self.assert_rejected(question, "ungrounded")

    def test_groundedness_is_skipped_without_a_source(self):
        """Topic-only generation has nothing to quote, so it must not be penalised."""
        question = mcq()
        question.pop("reference")
        kept, rejected = quality.validate_mcqs([question])
        self.assertEqual(len(kept), 1)
        self.assertEqual(rejected, Counter())

    def test_strips_letter_prefixes_before_comparing(self):
        question = mcq(
            options=[
                "A. Oxidative phosphorylation by ATP synthase",
                "B. Proton pumping by complex I",
                "C. Substrate-level phosphorylation in glycolysis",
                "D. Electron transfer to ubiquinone",
            ]
        )
        kept, _ = quality.validate_mcqs([question], source_text=SOURCE)
        self.assertEqual(len(kept), 1)

    def test_counts_each_rejection_reason(self):
        kept, rejected = quality.validate_mcqs(
            [
                mcq(),
                mcq(question="Which of the following is true of ATP?"),
                mcq(correct_index=9),
                "not even a dict",
            ],
            source_text=SOURCE,
        )
        self.assertEqual(len(kept), 1)
        self.assertEqual(rejected["lazy_stem"], 1)
        self.assertEqual(rejected["shape"], 2)


class NearDuplicateTests(unittest.TestCase):
    def test_reworded_repeats_collapse(self):
        a = quality.near_duplicate_key("What is the function of the mitochondria?")
        b = quality.near_duplicate_key("What do the mitochondria do?")
        self.assertTrue(quality.is_near_duplicate(b, [a]))

    def test_distinct_questions_on_the_same_topic_both_survive(self):
        a = quality.near_duplicate_key(
            "Which complex of the electron transport chain accepts electrons from NADH?"
        )
        b = quality.near_duplicate_key(
            "What gradient does ATP synthase use to phosphorylate ADP?"
        )
        self.assertFalse(quality.is_near_duplicate(b, [a]))

    def test_empty_key_is_never_a_duplicate(self):
        self.assertFalse(quality.is_near_duplicate(frozenset(), [frozenset({"atp"})]))

    def test_ignores_punctuation_and_case(self):
        a = quality.near_duplicate_key("ATP synthase phosphorylates ADP!")
        b = quality.near_duplicate_key("atp synthase phosphorylates adp")
        self.assertTrue(quality.is_near_duplicate(b, [a]))


class ApplyVerdictTests(unittest.TestCase):
    def batch(self, n):
        return [mcq(question=f"Question number {i} about oxidative metabolism?") for i in range(n)]

    def test_drops_the_questions_scored_below_the_threshold(self):
        questions = self.batch(10)
        verdicts = [{"index": i, "score": 5} for i in range(10)]
        verdicts[3]["score"] = 1
        verdicts[7]["score"] = 2

        kept, rejected = quality.apply_verdicts(questions, verdicts)

        self.assertEqual(len(kept), 8)
        self.assertEqual(rejected["review_score"], 2)
        self.assertNotIn(questions[3], kept)
        self.assertNotIn(questions[7], kept)

    def test_never_drops_more_than_the_floor_allows(self):
        """A critic that rejects everything must not leave the user with nothing."""
        questions = self.batch(10)
        verdicts = [{"index": i, "score": 1} for i in range(10)]

        kept, rejected = quality.apply_verdicts(questions, verdicts)

        self.assertEqual(len(kept), 6)  # 40% ceiling on rejections
        self.assertEqual(rejected["review_floor_kept"], 6)

    def test_unscored_questions_are_kept(self):
        questions = self.batch(4)
        kept, _ = quality.apply_verdicts(questions, [{"index": 0, "score": 5}])
        self.assertEqual(len(kept), 4)

    def test_survives_a_malformed_verdict_payload(self):
        questions = self.batch(3)
        for payload in (None, "nonsense", [{"nope": 1}], [{"index": 99, "score": 1}]):
            kept, _ = quality.apply_verdicts(questions, payload)
            self.assertEqual(len(kept), 3)


class ReviewMCQTests(unittest.IsolatedAsyncioTestCase):
    async def test_a_failed_review_keeps_the_batch(self):
        """The questions already passed the deterministic checks — a broken
        critic call must not deny the user their quiz."""
        async def boom(*args, **kwargs):
            raise RuntimeError("model unavailable")

        questions = [mcq()]
        kept, rejected = await quality.review_mcqs(questions, SOURCE, chat=boom)

        self.assertEqual(kept, questions)
        self.assertEqual(rejected, Counter())

    async def test_sends_the_correct_answer_and_reference_to_the_critic(self):
        captured = {}

        async def fake_chat(prompt, action_type, material_id=None, **kwargs):
            captured["prompt"] = prompt
            captured["action_type"] = action_type
            captured["temperature"] = kwargs.get("temperature")
            return ('{"verdicts": [{"index": 0, "score": 5}]}', 10)

        kept, _ = await quality.review_mcqs([mcq()], SOURCE, chat=fake_chat)

        self.assertEqual(len(kept), 1)
        self.assertEqual(captured["action_type"], "review_mcqs")
        self.assertEqual(captured["temperature"], 0.0)
        self.assertIn("* A. Oxidative phosphorylation by ATP synthase", captured["prompt"])
        self.assertIn("reference:", captured["prompt"])
        self.assertIn(SOURCE, captured["prompt"])

    def test_the_critic_is_told_near_miss_options_are_wanted(self):
        """Best-answer questions have partly-true wrong options on purpose. A
        critic told to reject "more than one defensible answer" deletes exactly
        those, so the prompt has to tell near-misses apart from true ties."""
        self.assertIn("do not penalise them", quality._REVIEW_PROMPT)
        self.assertIn("two options are equally good answers", quality._REVIEW_PROMPT)
        self.assertNotIn("more than one defensible answer", quality._REVIEW_PROMPT)

    async def test_an_empty_batch_makes_no_call(self):
        async def boom(*args, **kwargs):
            raise AssertionError("should not be called")

        kept, rejected = await quality.review_mcqs([], SOURCE, chat=boom)
        self.assertEqual(kept, [])
        self.assertEqual(rejected, Counter())


if __name__ == "__main__":
    unittest.main()
