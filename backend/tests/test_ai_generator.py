import json
import unittest
from typing import Optional
from unittest.mock import patch

from app.services.ai_generator import generator


class AIGeneratorTests(unittest.IsolatedAsyncioTestCase):
    async def test_generate_mcqs_accepts_difficulty_and_usmle_mode(self):
        captured: dict[str, str] = {}

        async def fake_chat(prompt: str, action_type: str, material_id: Optional[str] = None, **kwargs):
            captured["prompt"] = prompt
            captured["action_type"] = action_type
            captured["material_id"] = material_id or ""
            return (
                json.dumps(
                    {
                        "questions": [
                            {
                                "question": "Which finding best explains the presentation?",
                                "options": [
                                    "A. Mitral regurgitation",
                                    "B. Aortic stenosis",
                                    "C. Tricuspid atresia",
                                    "D. Pulmonary embolism",
                                ],
                                "correct_index": 1,
                                "explanation": "Because it matches the vignette.",
                                "reference": "Aortic stenosis produces a crescendo-decrescendo murmur.",
                            }
                        ]
                    }
                ),
                123,
            )

        with patch.object(generator, "_chat", fake_chat):
            questions = await generator.generate_mcqs(
                "Aortic stenosis produces a crescendo-decrescendo murmur radiating to the carotids.",
                count=1,
                material_id="mat-1",
                difficulty="hard",
                usmle_mode=True,
            )

        self.assertEqual(len(questions), 1)
        self.assertEqual(captured["action_type"], "generate_mcqs")
        self.assertEqual(captured["material_id"], "mat-1")
        self.assertIn("Difficulty target: hard.", captured["prompt"])
        self.assertIn("clinical vignette style", captured["prompt"])

    async def test_generate_flashcards_accepts_difficulty(self):
        captured: dict[str, str] = {}

        async def fake_chat(prompt: str, action_type: str, material_id: Optional[str] = None, **kwargs):
            captured["prompt"] = prompt
            captured["action_type"] = action_type
            return (
                json.dumps(
                    {
                        "flashcards": [
                            {
                                "id": "card-1",
                                "front": "What does ATP stand for?",
                                "back": "Adenosine triphosphate",
                            }
                        ]
                    }
                ),
                42,
            )

        with patch.object(generator, "_chat", fake_chat):
            cards = await generator.generate_flashcards(
                "Biology source text",
                count=1,
                material_id="mat-2",
                difficulty="medium",
            )

        self.assertEqual(cards[0]["id"], "card-1")
        self.assertEqual(captured["action_type"], "generate_flashcards")
        self.assertIn("Difficulty target: medium.", captured["prompt"])

    async def test_generate_fill_blank_accepts_difficulty(self):
        captured: dict[str, str] = {}

        async def fake_chat(prompt: str, action_type: str, material_id: Optional[str] = None, **kwargs):
            captured["prompt"] = prompt
            captured["action_type"] = action_type
            return (
                json.dumps(
                    {
                        "questions": [
                            {
                                "sentence": "The powerhouse of the cell is the _____.",
                                "answer": "mitochondrion",
                                "context": "Cell biology",
                            }
                        ]
                    }
                ),
                42,
            )

        with patch.object(generator, "_chat", fake_chat):
            questions = await generator.generate_fill_blank(
                "Cell biology source text",
                count=1,
                material_id="mat-3",
                difficulty="easy",
            )

        self.assertEqual(len(questions), 1)
        self.assertEqual(captured["action_type"], "generate_fill_blank")
        self.assertIn("Difficulty target: easy.", captured["prompt"])

    async def test_mcq_prompt_enforces_exam_quality_and_distractor_standards(self):
        captured: dict[str, str] = {}

        async def fake_chat(prompt: str, action_type: str, material_id: Optional[str] = None, **kwargs):
            captured["prompt"] = prompt
            return (
                json.dumps(
                    {
                        "questions": [
                            {
                                "question": "What happens when membrane permeability to potassium increases?",
                                "options": ["Hyperpolarization", "Depolarization", "No change", "Action potential firing"],
                                "correct_index": 0,
                                "explanation": "Hyperpolarization occurs as K+ exits down its electrochemical gradient.",
                            }
                        ]
                    }
                ),
                100,
            )

        with patch.object(generator, "_chat", fake_chat):
            await generator.generate_mcqs("Neuroscience lecture text", count=1)

        prompt = captured["prompt"]
        self.assertIn("High-Yield Focus", prompt)
        self.assertIn("The Cover Test", prompt)
        self.assertIn("Plausible Distractors", prompt)
        self.assertIn("Option Symmetry", prompt)
        self.assertIn("Diagnostic Explanations", prompt)
        self.assertIn("Prohibited Choices", prompt)
        self.assertIn("Single Best Answer", prompt)
        self.assertIn("Decided by the Stem", prompt)
        self.assertIn("Fair Difficulty", prompt)

    def test_best_answer_share_rises_with_difficulty(self):
        def rules(difficulty):
            return generator._generation_rules(difficulty, kind="mcq")

        self.assertIn("no more than one in five", rules("easy"))
        self.assertIn("about a third", rules("basic"))
        self.assertIn("about half", rules("medium"))
        self.assertIn("about three in four", rules("hard"))
        # Near-miss rules are an MCQ concern only.
        self.assertNotIn("Single Best Answer", generator._generation_rules("hard", kind="flashcard"))

    async def test_large_document_partitions_into_multiple_slices_even_for_low_count(self):
        batch_slices: list[str] = []

        async def fake_batch(slice_text: str, batch_count: int):
            batch_slices.append(slice_text)
            return [
                {
                    "question": f"Question about subject {len(batch_slices)}",
                    "options": ["A", "B", "C", "D"],
                    "correct_index": 0,
                }
            ]

        # ~51,000 characters text
        long_text = "Beginning content. " * 1000 + "Middle content. " * 1000 + "Ending content. " * 1000
        self.assertGreater(len(long_text), 40000)

        # Generating only 5 questions should still slice across the whole document
        questions = await generator._generate_batched(
            long_text,
            5,
            fake_batch,
            lambda q: generator._dedupe_key(q.get("question")),
        )

        self.assertGreaterEqual(len(batch_slices), 2)
        # Every region of the document reaches some batch — a student revising
        # the last chapter must still get questions on it.
        combined = " ".join(batch_slices)
        self.assertIn("Beginning content", combined)
        self.assertIn("Middle content", combined)
        self.assertIn("Ending content", combined)
        self.assertIn("Beginning content", batch_slices[0])
        self.assertEqual(len(questions), len(batch_slices))

    async def test_no_slice_is_truncated_away_on_a_very_long_document(self):
        """Every character of a large document lands in some slice.

        The old 8k-token per-slice cap dropped the tail of each slice, so a long
        PDF lost its content in an invisible comb pattern rather than an honest
        prefix.
        """
        seen: list[str] = []

        async def fake_batch(slice_text: str, batch_count: int):
            seen.append(slice_text)
            return []

        # ~600k characters, well past the old 6 x 32k ceiling.
        marker_count = 3000
        long_text = "".join(f"Section {i} discusses topic {i}. " * 6 for i in range(marker_count))
        self.assertGreater(len(long_text), 500_000)

        await generator._generate_batched(
            long_text, 30, fake_batch, lambda q: generator._dedupe_key(q.get("question"))
        )

        # Parallel batches are capped; the extra calls are the top-up rounds.
        self.assertLessEqual(len(seen), generator._MAX_BATCHES + generator._TOP_UP_ROUNDS)
        parallel = seen[: generator._MAX_BATCHES]
        combined = " ".join(
            generator._truncate(s, max_tokens=generator._SLICE_TOKEN_BUDGET) for s in parallel
        )
        for marker in (0, marker_count // 2, marker_count - 1):
            self.assertIn(f"Section {marker} discusses", combined)


if __name__ == "__main__":
    unittest.main()


class MCQQualityGateTests(unittest.IsolatedAsyncioTestCase):
    """The verify flag is what the routes use to gate the critic to paid plans."""

    SOURCE = (
        "ATP synthase uses the proton gradient across the inner mitochondrial "
        "membrane to phosphorylate ADP into ATP during oxidative phosphorylation."
    )

    # Deliberately distinct questions — near-identical stems are collapsed by
    # the duplicate filter, which would trigger top-up rounds and muddy the
    # call-count assertions below.
    QUESTIONS = [
        ("Which gradient does ATP synthase harness to phosphorylate ADP?",
         ["The proton gradient across the inner membrane",
          "The sodium gradient across the outer membrane",
          "The calcium gradient stored in the cristae",
          "The chloride gradient spanning the matrix"]),
        ("Where in the mitochondrion is the respiratory chain located?",
         ["Embedded in the inner mitochondrial membrane",
          "Dissolved freely within the matrix fluid",
          "Anchored to the outer mitochondrial membrane",
          "Bound to ribosomes in the intermembrane space"]),
        ("What is the immediate product of oxidative phosphorylation?",
         ["Adenosine triphosphate produced from ADP",
          "Reduced nicotinamide adenine dinucleotide",
          "Pyruvate exported into the cytosol",
          "Acetyl coenzyme A entering the cycle"]),
    ]

    def _payload(self, n=3):
        return json.dumps(
            {
                "questions": [
                    {
                        "question": stem,
                        "options": options,
                        "correct_index": 0,
                        "explanation": "ATP synthase phosphorylates ADP using the gradient.",
                        "reference": "ATP synthase uses the proton gradient to phosphorylate ADP into ATP.",
                    }
                    for stem, options in self.QUESTIONS[:n]
                ]
            }
        )

    async def test_unverified_generation_makes_one_call_per_batch(self):
        actions: list[str] = []

        async def fake_chat(prompt, action_type, material_id=None, **kwargs):
            actions.append(action_type)
            return (self._payload(), 10)

        with patch.object(generator, "_chat", fake_chat):
            questions = await generator.generate_mcqs(self.SOURCE, count=3, verify=False)

        self.assertEqual(actions, ["generate_mcqs"])
        self.assertEqual(len(questions), 3)

    async def test_verified_generation_adds_a_review_call(self):
        actions: list[str] = []

        async def fake_chat(prompt, action_type, material_id=None, **kwargs):
            actions.append(action_type)
            if action_type == "review_mcqs":
                return ('{"verdicts": [{"index": 0, "score": 1}, {"index": 1, "score": 5}, {"index": 2, "score": 5}]}', 5)
            return (self._payload(), 10)

        with patch.object(generator, "_chat", fake_chat):
            questions = await generator.generate_mcqs(self.SOURCE, count=3, verify=True)

        self.assertEqual(actions[0], "generate_mcqs")
        self.assertIn("review_mcqs", actions)
        # One question scored below the keep threshold, so fewer come back.
        self.assertLess(len(questions), 3)

    async def test_questions_violating_the_prompt_rules_are_dropped(self):
        payload = json.dumps(
            {
                "questions": [
                    {
                        "question": "Which of the following is true of ATP synthase?",
                        "options": ["Alpha one", "Beta two", "Gamma three", "Delta four"],
                        "correct_index": 0,
                        "explanation": "Lazy stem, should not survive.",
                        "reference": "ATP synthase uses the proton gradient to phosphorylate ADP.",
                    },
                    {
                        "question": "Which subunit of ATP synthase binds ADP during catalysis?",
                        "options": [
                            "The F1 catalytic head",
                            "The Fo membrane rotor",
                            "The peripheral stalk",
                            "All of the above",
                        ],
                        "correct_index": 0,
                        "explanation": "Banned option, should not survive.",
                        "reference": "ATP synthase uses the proton gradient to phosphorylate ADP.",
                    },
                    {
                        "question": "Which gradient does ATP synthase harness to phosphorylate ADP?",
                        "options": [
                            "The proton gradient across the inner membrane",
                            "The sodium gradient across the outer membrane",
                            "The calcium gradient across the cristae",
                            "The chloride gradient across the matrix",
                        ],
                        "correct_index": 0,
                        "explanation": "This one is well formed and grounded.",
                        "reference": "ATP synthase uses the proton gradient to phosphorylate ADP into ATP.",
                    },
                ]
            }
        )

        async def fake_chat(prompt, action_type, material_id=None, **kwargs):
            return (payload, 10)

        with patch.object(generator, "_chat", fake_chat):
            questions = await generator.generate_mcqs(self.SOURCE, count=3, verify=False)

        self.assertEqual(len(questions), 1)
        self.assertIn("gradient", questions[0]["question"])

    async def test_mcqs_use_the_mcq_model_chain(self):
        captured: dict = {}

        async def fake_chat(prompt, action_type, material_id=None, **kwargs):
            captured[action_type] = kwargs.get("model_chain")
            return (self._payload(1), 10)

        with patch.object(generator, "_chat", fake_chat):
            await generator.generate_mcqs(self.SOURCE, count=1)

        from app.core.config import settings

        self.assertEqual(captured["generate_mcqs"], settings.mcq_model_chain)

    async def test_flashcards_stay_on_the_general_generation_chain(self):
        captured: dict = {}

        async def fake_chat(prompt, action_type, material_id=None, **kwargs):
            captured[action_type] = kwargs.get("model_chain")
            return (json.dumps({"flashcards": [{"front": "ATP", "back": "Energy currency"}]}), 10)

        with patch.object(generator, "_chat", fake_chat):
            await generator.generate_flashcards("Some text", count=1)

        # None means _chat falls back to settings.generation_model_chain.
        self.assertIsNone(captured["generate_flashcards"])


class MalformedResponseTests(unittest.IsolatedAsyncioTestCase):
    """A truncated response used to lose the whole batch and 500 the request."""

    def test_malformed_json_is_treated_as_transient(self):
        self.assertTrue(generator._is_transient(generator._MalformedResponseError("truncated")))

    async def test_chat_retries_unparseable_json_then_succeeds(self):
        attempts = {"n": 0}

        class FakeResponse:
            def __init__(self, text):
                self.text = text
                self.usage_metadata = None

        async def fake_generate_content(*, model, contents, config):
            attempts["n"] += 1
            if attempts["n"] == 1:
                return FakeResponse('{"questions": [{"question": "cut off mid')
            return FakeResponse('{"questions": []}')

        with patch.object(generator._client.aio.models, "generate_content", fake_generate_content), \
                patch.object(generator, "_spawn_log", lambda coro: coro.close()), \
                patch.object(generator.asyncio, "sleep", _no_sleep):
            payload, _tokens = await generator._chat("prompt", "generate_mcqs")

        self.assertEqual(attempts["n"], 2)
        self.assertEqual(json.loads(payload), {"questions": []})


async def _no_sleep(_seconds):
    return None


class ExplanationLetterTests(unittest.TestCase):
    """Explanations name the answer by letter; shuffling must not strand them.

    Before this, "The correct answer is D." sat under a ticked option A — the
    student is told two different things on the same screen.
    """

    def shuffled(self, question, seed):
        import random

        random.seed(seed)
        return generator._shuffle_mcq_options([dict(question)])[0]

    def test_explanation_letters_follow_the_options_through_the_shuffle(self):
        question = {
            "options": ["Urea cycle disorder", "Phenylketonuria", "Galactosaemia", "MSUD"],
            "correct_index": 1,
            "explanation": "The correct answer is B. Phenylketonuria is a defect of "
                           "phenylalanine hydroxylase. Options A, C, and D involve other pathways.",
        }
        # Several seeds, because the bug only shows for permutations that move
        # the answer, and a single seed could pick the identity one.
        for seed in range(10):
            q = self.shuffled(question, seed)
            answer_letter = chr(65 + q["correct_index"])
            self.assertIn(
                f"The correct answer is {answer_letter}.",
                q["explanation"],
                f"seed {seed}: explanation contradicts correct_index",
            )
            distractors = sorted(
                letter for letter in "ABCD" if letter != answer_letter
            )
            named = sorted(
                q["explanation"].split("Options ")[1].split(" involve")[0].replace("and ", "").replace(",", "").split()
            )
            self.assertEqual(named, distractors, f"seed {seed}: wrong distractors named")
            # The letters moved with the content they describe.
            self.assertEqual(q["options"][q["correct_index"]], "Phenylketonuria")

    def test_an_already_stale_letter_is_realigned_before_the_shuffle(self):
        # What a row banked before this fix looks like: stored options say the
        # answer is index 0, the stored explanation still says D.
        question = {
            "options": ["Intoxication effects", "Complex molecules", "Carbohydrate", "Energy deficiency"],
            "correct_index": 0,
            "explanation": "The correct answer is D. PKU is listed under intoxication "
                           "effects. Options A, B, and C are other categories.",
        }
        for seed in range(10):
            q = self.shuffled(question, seed)
            answer_letter = chr(65 + q["correct_index"])
            self.assertIn(f"The correct answer is {answer_letter}.", q["explanation"])
            self.assertEqual(q["options"][q["correct_index"]], "Intoxication effects")

    def test_the_word_introducing_the_letters_is_not_rewritten(self):
        # "Choice" and "Alternatives" open with a letter in the A-H range, so a
        # substitution across the whole match would mangle the word itself.
        self.assertEqual(
            generator._relabel_letter_refs(
                "Choice C and Alternatives A and D are distractors.",
                {"C": "B", "B": "C"},
            ),
            "Choice B and Alternatives A and D are distractors.",
        )

    def test_letters_that_are_not_option_references_are_left_alone(self):
        for text in (
            "The answer is A protein produced in the liver.",
            "The correct answer is vitamin B12 deficiency.",
            "Blood group B individuals carry the B antigen.",
        ):
            self.assertEqual(
                generator._relabel_letter_refs(text, {"A": "C", "B": "D"}),
                text,
                f"rewrote a non-option letter in: {text}",
            )

    def test_an_explanation_naming_no_letter_is_untouched(self):
        question = {
            "options": ["ATP synthase", "Complex I", "Glycolysis", "Ubiquinone"],
            "correct_index": 0,
            "explanation": "ATP synthase uses the proton gradient to phosphorylate ADP.",
        }
        q = self.shuffled(question, 3)
        self.assertEqual(
            q["explanation"],
            "ATP synthase uses the proton gradient to phosphorylate ADP.",
        )


# The exact 429 body Gemini returned in production on the free tier, trimmed to
# the parts the retry logic reads.
_FREE_TIER_429 = (
    "429 RESOURCE_EXHAUSTED. {'error': {'code': 429, 'message': 'You exceeded your "
    "current quota, please check your plan and billing details.\\n* Quota exceeded for "
    "metric: generativelanguage.googleapis.com/generate_content_free_tier_requests, "
    "limit: 10, model: gemini-2.5-flash-lite\\nPlease retry in 14.502009193s.', "
    "'status': 'RESOURCE_EXHAUSTED', 'details': [{'@type': "
    "'type.googleapis.com/google.rpc.RetryInfo', 'retryDelay': '14s'}]}}"
)


class RateLimitClassificationTests(unittest.TestCase):
    def test_free_tier_quota_error_reads_as_a_rate_limit(self):
        self.assertTrue(generator._is_rate_limit(Exception(_FREE_TIER_429)))

    def test_capacity_error_is_not_a_rate_limit(self):
        overloaded = Exception("503 UNAVAILABLE. This model is currently experiencing high demand.")
        self.assertFalse(generator._is_rate_limit(overloaded))
        self.assertTrue(generator._is_transient(overloaded), "still worth retrying")

    def test_status_code_attribute_wins_over_message_text(self):
        class APIError(Exception):
            code = 503
        # Mentions 429 in passing, but the code says capacity.
        self.assertFalse(generator._is_rate_limit(APIError("see error 429 docs")))

    def test_retry_delay_is_read_from_the_response(self):
        self.assertEqual(generator._retry_delay_seconds(Exception(_FREE_TIER_429)), 14.0)

    def test_retry_delay_falls_back_to_the_prose_form(self):
        exc = Exception("Quota exceeded. Please retry in 7.25s.")
        self.assertEqual(generator._retry_delay_seconds(exc), 7.25)

    def test_absent_retry_delay_is_none(self):
        self.assertIsNone(generator._retry_delay_seconds(Exception("429 RESOURCE_EXHAUSTED")))


class RateLimitRetryTests(unittest.IsolatedAsyncioTestCase):
    """A per-model quota must move the call down the chain, not repeat the model."""

    async def _run(self, fail_with, chain):
        tried = []

        class FakeResponse:
            text = '{"questions": []}'
            usage_metadata = None

        async def fake_generate_content(*, model, contents, config):
            tried.append(model)
            if len(tried) <= fail_with:
                raise Exception(_FREE_TIER_429)
            return FakeResponse()

        with patch.object(generator._client.aio.models, "generate_content", fake_generate_content), \
                patch.object(generator, "_spawn_log", lambda coro: coro.close()), \
                patch.object(generator.asyncio, "sleep", _no_sleep):
            await generator._chat("prompt", "generate_mcqs", model_chain=chain)
        return tried

    async def test_quota_error_advances_to_the_next_model(self):
        tried = await self._run(fail_with=1, chain=["flash-lite", "flash", "pro"])
        self.assertEqual(
            tried, ["flash-lite", "flash"],
            "a rate-limited model must not be retried — its quota has not reset",
        )

    async def test_each_quota_error_walks_one_step_down_the_chain(self):
        tried = await self._run(fail_with=2, chain=["flash-lite", "flash", "pro"])
        self.assertEqual(tried, ["flash-lite", "flash", "pro"])

    async def test_capacity_error_still_repeats_the_same_model_once(self):
        """The old behaviour, preserved: a 503 spike often clears in seconds."""
        tried = []

        class FakeResponse:
            text = '{"questions": []}'
            usage_metadata = None

        async def fake_generate_content(*, model, contents, config):
            tried.append(model)
            if len(tried) == 1:
                raise Exception("503 UNAVAILABLE. high demand")
            return FakeResponse()

        with patch.object(generator._client.aio.models, "generate_content", fake_generate_content), \
                patch.object(generator, "_spawn_log", lambda coro: coro.close()), \
                patch.object(generator.asyncio, "sleep", _no_sleep):
            await generator._chat("prompt", "generate_mcqs", model_chain=["flash-lite", "flash"])

        self.assertEqual(tried, ["flash-lite", "flash-lite"])

    async def test_exhausted_chain_waits_the_delay_google_asked_for(self):
        waits = []

        async def record_sleep(seconds):
            waits.append(seconds)

        async def always_rate_limited(*, model, contents, config):
            raise Exception(_FREE_TIER_429)

        with patch.object(generator._client.aio.models, "generate_content", always_rate_limited), \
                patch.object(generator, "_spawn_log", lambda coro: coro.close()), \
                patch.object(generator.asyncio, "sleep", record_sleep):
            with self.assertRaises(generator.GenerationUnavailableError):
                await generator._chat("prompt", "generate_mcqs", model_chain=["only-model"])

        # Once the one model is spent, the waits come from Google's retryDelay
        # (14s + jitter) rather than our own 1/2/4s ramp.
        self.assertTrue(waits, "should have waited at least once")
        self.assertTrue(
            all(w >= 14.0 for w in waits),
            f"expected Google's 14s delay to be honoured, got {waits}",
        )
        self.assertTrue(
            all(w <= generator._MAX_RATE_LIMIT_BACKOFF * 1.5 for w in waits),
            f"wait should stay capped, got {waits}",
        )
