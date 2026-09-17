"""
Moving between sections, and — more importantly — not moving.

A false positive here is the expensive direction. Skipping a section the
student was still working through costs them marks they would have earned, and
does it silently: the rail moves, the patient keeps answering, and nothing
looks wrong until the report.
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from app.services.case_engine import navigation as nav  # noqa: E402


class AdvanceTest(unittest.TestCase):
    def test_a_bare_instruction_moves_one_section(self):
        self.assertEqual(nav.resolve("let's move on", "biodata"),
                         "presenting_complaint")
        self.assertEqual(nav.resolve("next section", "hpc"), "systemic_review")

    def test_politeness_does_not_hide_the_instruction(self):
        self.assertEqual(
            nav.resolve("okay doctor, I'm done with bio data", "biodata"),
            "presenting_complaint")

    def test_a_named_section_is_jumped_to_directly(self):
        self.assertEqual(nav.resolve("can we move to the drug history", "hpc"),
                         "drug_history")
        self.assertEqual(nav.resolve("move to past medical history", "biodata"),
                         "past_history")

    def test_done_with_a_section_leaves_it_rather_than_entering_it(self):
        # "done with the drug history" must not open the drug history.
        self.assertEqual(nav.resolve("that's all for the drug history", "hpc"),
                         "family_history")

    def test_abbreviations_students_actually_say(self):
        self.assertEqual(nav.resolve("move on to pmh", "hpc"), "past_history")
        self.assertEqual(nav.resolve("let's go to the systemic review", "hpc"),
                         "systemic_review")

    def test_asking_for_the_section_already_open_does_nothing(self):
        self.assertIsNone(nav.resolve("move to the bio data", "biodata"))

    def test_there_is_nothing_after_the_last_section(self):
        self.assertIsNone(nav.next_phase("management"))
        self.assertIsNone(nav.resolve("next section", "management"))


class NotAnInstructionTest(unittest.TestCase):
    """Clinical questions that contain the words a command is made of."""

    CLINICAL = [
        ("does the pain move to your back", "hpc"),
        ("has the pain moved anywhere", "hpc"),
        ("can you move your leg", "examination"),
        ("have you moved your bowels today", "systemic_review"),
        ("what treatment have you had", "management"),
        ("are you on any medications", "drug_history"),
        ("go on", "hpc"),
        ("tell me more", "hpc"),
        ("where is the pain", "hpc"),
        ("did it move down to the right side", "hpc"),
        ("when did you last pass urine", "systemic_review"),
        ("do you smoke or drink", "social_history"),
    ]

    def test_none_of_these_change_the_section(self):
        for utterance, phase in self.CLINICAL:
            with self.subTest(utterance=utterance):
                self.assertIsNone(
                    nav.resolve(utterance, phase),
                    f"{utterance!r} was mistaken for an instruction")

    def test_go_on_means_keep_talking(self):
        # Said to a patient, "go on" is encouragement, not navigation. If this
        # ever advances, a student encouraging a patient mid-story loses the
        # rest of that section.
        self.assertIsNone(nav.resolve("go on", "hpc"))
        self.assertIsNone(nav.resolve("please go on doctor", "hpc"))


class OrderTest(unittest.TestCase):
    def test_the_rail_and_the_engine_agree_on_the_order(self):
        # The app's rail paints 13 segments; if these drift, a tap lands on the
        # wrong section.
        self.assertEqual(len(nav.CLERKING_PHASES), 13)
        self.assertEqual(nav.CLERKING_PHASES[0], "biodata")
        self.assertEqual(nav.CLERKING_PHASES[-1], "management")

    def test_every_phase_has_a_label(self):
        for phase in nav.CLERKING_PHASES:
            self.assertIn(phase, nav.LABELS)

    def test_every_synonym_resolves_to_a_real_phase(self):
        for spoken, phase in nav._SYNONYMS.items():
            self.assertIn(phase, nav.CLERKING_PHASES,
                          f"{spoken!r} maps to unknown phase {phase!r}")


if __name__ == "__main__":
    unittest.main()
