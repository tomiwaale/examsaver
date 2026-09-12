import json
import unittest
from unittest.mock import patch

from fastapi import HTTPException

from app.api.routes import generate as generate_routes
from app.services import plan_enforcement
from app.services.ai_generator import generator
from app.services.document_processor.embedder import GroundingHit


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


class TopicInputTests(unittest.TestCase):
    def test_collapses_whitespace(self):
        self.assertEqual(
            generate_routes._clean_topic("  the   Krebs \n cycle "),
            "the Krebs cycle",
        )

    def test_rejects_topics_that_are_too_short(self):
        for bad in ["", "   ", "a"]:
            with self.assertRaises(HTTPException) as ctx:
                generate_routes._clean_topic(bad)
            self.assertEqual(ctx.exception.status_code, 422)

    def test_truncates_to_the_max_length(self):
        cleaned = generate_routes._clean_topic("x" * 500)
        self.assertEqual(len(cleaned), generate_routes._MAX_TOPIC_LEN)

    def test_material_title_is_elided_when_long(self):
        title = generate_routes._material_title_for("y" * 120)
        self.assertEqual(len(title), 78)
        self.assertTrue(title.endswith("…"))

    def test_material_title_left_alone_when_short(self):
        self.assertEqual(
            generate_routes._material_title_for("Krebs cycle"), "Krebs cycle"
        )


class ConceptLengthTests(unittest.TestCase):
    """The explainer is fed whole questions, not just short terms."""

    def test_a_full_exam_question_survives_intact(self):
        # Representative of a USMLE vignette, which the "Explain this" chip
        # sends verbatim off a missed answer.
        question = (
            "A 54-year-old man with a history of poorly controlled type 2 "
            "diabetes mellitus presents with a two-week history of progressive "
            "dyspnoea on exertion and bilateral ankle swelling. On examination "
            "his jugular venous pressure is elevated and auscultation reveals "
            "an S3 gallop. Which of the following best explains the underlying "
            "pathophysiology of his presentation?"
        )
        self.assertGreater(len(question), generate_routes._MAX_TOPIC_LEN)

        cleaned = generate_routes._clean_topic(
            question, max_len=generate_routes._MAX_CONCEPT_LEN
        )
        self.assertEqual(cleaned, question)

    def test_the_topic_cap_would_have_mangled_it(self):
        # Guards the regression directly: the default cap is for topics only.
        question = "x" * 600
        self.assertEqual(
            len(generate_routes._clean_topic(question)),
            generate_routes._MAX_TOPIC_LEN,
        )

    def test_concepts_are_still_capped_eventually(self):
        cleaned = generate_routes._clean_topic(
            "y" * 5000, max_len=generate_routes._MAX_CONCEPT_LEN
        )
        self.assertEqual(len(cleaned), generate_routes._MAX_CONCEPT_LEN)

    def test_the_request_model_accepts_a_long_concept(self):
        req = generate_routes.ExplainRequest(concept="z" * 900)
        self.assertEqual(len(req.concept), 900)


class GroundingSourceTests(unittest.TestCase):
    def test_dedupes_by_material_keeping_the_strongest_hit(self):
        hits = [
            GroundingHit("chunk a", "mat-1", "Biochem L4", 0.71),
            GroundingHit("chunk b", "mat-1", "Biochem L4", 0.88),
            GroundingHit("chunk c", "mat-2", "Physiology", 0.80),
        ]
        sources = generate_routes._grounding_sources(hits)

        self.assertEqual([s["material_id"] for s in sources], ["mat-1", "mat-2"])
        self.assertEqual(sources[0]["similarity"], 0.88)

    def test_empty_hits_produce_no_sources(self):
        self.assertEqual(generate_routes._grounding_sources([]), [])


class TopicRawTextTests(unittest.TestCase):
    questions = [{
        "question": "Where does the Krebs cycle occur?",
        "options": ["A. Nucleus", "B. Mitochondrial matrix"],
        "correct_index": 1,
        "explanation": "It runs in the matrix.",
    }]

    def test_captures_topic_context_and_answers(self):
        text = generate_routes._topic_raw_text(
            "Krebs cycle", "Extract from lecture 4", self.questions
        )
        self.assertIn("Topic: Krebs cycle", text)
        self.assertIn("Extract from lecture 4", text)
        self.assertIn("Where does the Krebs cycle occur?", text)
        self.assertIn("Answer: B. Mitochondrial matrix", text)
        self.assertIn("It runs in the matrix.", text)

    def test_omits_the_source_section_when_ungrounded(self):
        text = generate_routes._topic_raw_text("Krebs cycle", "", self.questions)
        self.assertNotIn("Source extracts", text)
        self.assertIn("Topic: Krebs cycle", text)

    def test_survives_an_out_of_range_correct_index(self):
        broken = [{"question": "Q?", "options": ["A. One"], "correct_index": 7}]
        text = generate_routes._topic_raw_text("Topic", "", broken)
        self.assertIn("Q1. Q?", text)
        self.assertNotIn("Answer:", text)


class ConceptKeyTests(unittest.TestCase):
    """The cache key decides whether a repeat question costs a Gemini call."""

    def test_case_and_whitespace_do_not_split_the_cache(self):
        variants = [
            "The Krebs cycle",
            "the krebs cycle",
            "  The   Krebs\n cycle  ",
            "THE KREBS CYCLE",
        ]
        keys = {generate_routes._concept_key(v) for v in variants}
        self.assertEqual(len(keys), 1)

    def test_trailing_punctuation_does_not_split_the_cache(self):
        self.assertEqual(
            generate_routes._concept_key("What is glycolysis?"),
            generate_routes._concept_key("what is glycolysis"),
        )

    def test_different_concepts_get_different_keys(self):
        self.assertNotEqual(
            generate_routes._concept_key("Krebs cycle"),
            generate_routes._concept_key("Glycolysis"),
        )

    def test_key_is_a_sha256_hex_digest(self):
        key = generate_routes._concept_key("Krebs cycle")
        self.assertEqual(len(key), 64)
        int(key, 16)  # raises if it is not hex

    def test_internal_punctuation_is_preserved(self):
        # Stripping only the ends: "E. coli" and "E coli" are different asks.
        self.assertNotEqual(
            generate_routes._concept_key("E. coli"),
            generate_routes._concept_key("E coli"),
        )


class TopicQuizQuotaTests(unittest.TestCase):
    def test_raises_402_at_the_cap(self):
        with self.assertRaises(HTTPException) as ctx:
            plan_enforcement.enforce_topic_quiz_quota(
                _limits(topic_quizzes_per_month=5, topic_quizzes_used=5)
            )
        self.assertEqual(ctx.exception.status_code, 402)
        self.assertEqual(ctx.exception.detail["reason"], "topic_quiz_limit")
        self.assertEqual(ctx.exception.detail["required_plan"], "standard")

    def test_allows_a_user_under_the_cap(self):
        plan_enforcement.enforce_topic_quiz_quota(
            _limits(topic_quizzes_per_month=5, topic_quizzes_used=4)
        )

    def test_unlimited_plans_are_never_blocked(self):
        plan_enforcement.enforce_topic_quiz_quota(
            _limits(plan="premium", topic_quizzes_per_month=-1, topic_quizzes_used=9999)
        )

    def test_standard_users_are_pointed_at_premium(self):
        with self.assertRaises(HTTPException) as ctx:
            plan_enforcement.enforce_topic_quiz_quota(
                _limits(plan="standard", topic_quizzes_per_month=30, topic_quizzes_used=30)
            )
        self.assertEqual(ctx.exception.detail["required_plan"], "premium")


class TopicGenerationTests(unittest.IsolatedAsyncioTestCase):
    payload = json.dumps({
        "questions": [{
            "question": "Q?",
            "options": ["A. One", "B. Two", "C. Three", "D. Four"],
            "correct_index": 0,
            "explanation": "Because.",
        }]
    })

    def _fake_chat(self, captured):
        async def fake_chat(prompt, action_type, **kwargs):
            captured["prompt"] = prompt
            captured["action_type"] = action_type
            return self.payload, 42
        return fake_chat

    async def test_grounded_generation_embeds_the_source_material(self):
        captured = {}
        with patch.object(generator, "_chat", self._fake_chat(captured)):
            await generator.generate_mcqs_from_topic(
                "Krebs cycle", 5, context="ATP is produced in the matrix."
            )

        self.assertIn("ATP is produced in the matrix.", captured["prompt"])
        self.assertIn("learner's own course notes", captured["prompt"])
        # Grounded topic quizzes are logged apart from challenge/room ones.
        self.assertEqual(captured["action_type"], "topic_mcq")

    async def test_ungrounded_generation_keeps_the_legacy_action_type(self):
        captured = {}
        with patch.object(generator, "_chat", self._fake_chat(captured)):
            await generator.generate_mcqs_from_topic("Krebs cycle", 5)

        self.assertNotIn("course notes", captured["prompt"])
        self.assertEqual(captured["action_type"], "challenge_topic_mcq")

    async def test_difficulty_reaches_the_prompt(self):
        captured = {}
        with patch.object(generator, "_chat", self._fake_chat(captured)):
            await generator.generate_mcqs_from_topic(
                "Krebs cycle", 5, difficulty="hard"
            )
        self.assertIn("Difficulty target: hard", captured["prompt"])

    async def test_explainer_asks_for_markdown_and_grounds_when_it_can(self):
        captured = {}

        async def fake_chat(prompt, action_type, **kwargs):
            captured["prompt"] = prompt
            captured["action_type"] = action_type
            captured["json_output"] = kwargs.get("json_output")
            return "## Definition\nSomething.", 10

        with patch.object(generator, "_chat", fake_chat):
            text = await generator.explain_concept(
                "Opportunity cost", context="Notes on scarcity."
            )

        self.assertEqual(text, "## Definition\nSomething.")
        self.assertIn("Notes on scarcity.", captured["prompt"])
        self.assertIn("Common mistakes", captured["prompt"])
        self.assertEqual(captured["action_type"], "concept_explainer")
        # Prose, not JSON — the sheet renders it as markdown.
        self.assertFalse(captured["json_output"])

    async def test_explainer_is_told_the_input_may_be_a_whole_question(self):
        captured = {}

        async def fake_chat(prompt, action_type, **kwargs):
            captured["prompt"] = prompt
            return "text", 10

        with patch.object(generator, "_chat", fake_chat):
            await generator.explain_concept(
                "Which of the following best describes glycolysis?"
            )

        # Without this the model is asked to "explain this concept" and handed
        # a multiple-choice stem, which it answers instead of teaching.
        self.assertIn("whole exam", captured["prompt"])
        self.assertIn("Which of the following best describes glycolysis?",
                      captured["prompt"])


if __name__ == "__main__":
    unittest.main()
