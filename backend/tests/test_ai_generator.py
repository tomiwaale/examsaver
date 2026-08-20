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
                                "question": "What is the diagnosis?",
                                "options": ["A. One", "B. Two", "C. Three", "D. Four"],
                                "correct_index": 1,
                                "explanation": "Because it matches the vignette.",
                            }
                        ]
                    }
                ),
                123,
            )

        with patch.object(generator, "_chat", fake_chat):
            questions = await generator.generate_mcqs(
                "Clinical source text",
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


if __name__ == "__main__":
    unittest.main()
