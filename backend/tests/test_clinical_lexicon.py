"""
The leak check.

Two failure directions, and they are not equally bad. A missed leak puts an
invented clinical fact in front of a doctor. A false leak costs one fallback to
authored text, which the student cannot tell from a normal reply. So the tests
are strict about what must be caught and tolerant about what must pass.
"""
import json
import os
import unittest

from app.services.case_engine import lexicon as L

SEED_PATH = os.path.join(
    os.path.dirname(__file__), "..", "..", "supabase", "seed", "clinical_cases",
    "acute_appendicitis_01.json",
)


def load_seed() -> dict:
    with open(SEED_PATH, encoding="utf-8") as fh:
        return json.load(fh)


class MustCatchTest(unittest.TestCase):
    def setUp(self):
        self.lex = L.build_lexicon(load_seed(), "hpc")

    def assertLeaks(self, text, kind):
        report = self.lex.check(text)
        self.assertFalse(report.ok, msg=text)
        self.assertIn(kind, report.kinds, msg=f"{text} -> {report.kinds}")

    def test_a_falsified_count(self):
        # The case says he vomited twice.
        self.assertLeaks("I vomited five times yesterday.", "number")

    def test_a_falsified_severity(self):
        self.assertLeaks("The pain is 9 out of 10.", "number")

    def test_an_invented_duration(self):
        self.assertLeaks("It has been paining me for 14 days.", "number")

    def test_an_invented_drug_dose(self):
        # The highest-consequence failure the product has.
        self.assertLeaks("They gave me ceftriaxone 2 g at the chemist.", "dose")

    def test_a_dose_that_exists_elsewhere_but_not_as_written(self):
        self.assertLeaks("I was given 750 mg of something.", "dose")

    def test_invented_clinical_findings(self):
        self.assertLeaks(
            "I have been having haematemesis and melaena with hepatosplenomegaly.",
            "vocabulary")

    def test_a_patient_announcing_the_diagnosis(self):
        # `truth` is excluded from the lexicon precisely so this cannot pass.
        report = self.lex.check(
            "The doctor said it is appendicitis and I need appendicectomy urgently.")
        self.assertFalse(report.ok)


class MustPassTest(unittest.TestCase):
    def setUp(self):
        self.lex = L.build_lexicon(load_seed(), "hpc")

    def assertClean(self, text):
        report = self.lex.check(text)
        self.assertTrue(report.ok, msg=f"{text} -> {[l.as_dict() for l in report.leaks]}")

    def test_faithful_paraphrase(self):
        self.assertClean("My belly has been paining me for two days now.")

    def test_the_authored_answer_itself(self):
        # Whatever else happens, the fallback text must never be judged a leak —
        # it is what a rejected turn falls back TO.
        case = load_seed()
        for entry in case["history"]["hpc"]:
            self.assertClean(entry["patient_says"])

    def test_every_authored_patient_line_in_the_case(self):
        case = load_seed()
        for phase, entries in case["history"].items():
            lex = L.build_lexicon(case, phase)
            for entry in entries:
                report = lex.check(entry["patient_says"])
                self.assertTrue(report.ok, msg=f"{phase}/{entry['id']}: "
                                              f"{[l.as_dict() for l in report.leaks]}")

    def test_nigerian_english_register(self):
        # The persona speaks this way. Register is not policed; invention is.
        self.assertClean("I no fit chop since yesterday, my appetite just go.")

    def test_spelled_numbers_match_authored_digits(self):
        # The case authors "I am 22 years old"; a model paraphrasing it writes
        # the words. "twenty two" must resolve to 22, not to 20 and 2.
        biodata = L.build_lexicon(load_seed(), "biodata")
        report = biodata.check("I am twenty two years old.")
        self.assertTrue(report.ok, msg=[l.as_dict() for l in report.leaks])
        self.assertTrue(biodata.check("I am 22 years old.").ok)

    def test_a_falsified_age_still_leaks(self):
        biodata = L.build_lexicon(load_seed(), "biodata")
        self.assertFalse(biodata.check("I am thirty five years old.").ok)

    def test_ordinary_conversational_words(self):
        self.assertClean(
            "Honestly doctor I cannot remember exactly, but I think it started "
            "around that time and it has been getting worse since then.")

    def test_a_single_novel_word_is_paraphrase_not_invention(self):
        self.assertClean("The pain is really unbearable when I move.")

    def test_empty_and_whitespace_are_safe(self):
        for text in ("", "   ", None, 7):
            self.assertTrue(self.lex.check(text).ok)


class ScopeTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()

    def test_numbers_are_scoped_to_the_phase(self):
        # 37.9 is the examination temperature. A history answer has no business
        # producing it, and numbers are exact so the tightness is free.
        history = L.build_lexicon(self.case, "hpc")
        exam = L.build_lexicon(self.case, "examination")
        self.assertFalse(history.check("My temperature was 37.9.").ok)
        self.assertTrue(exam.check("Temperature 37.9 degrees Celsius.").ok)

    def test_vocabulary_is_drawn_from_the_whole_case(self):
        # The register is consistent across phases; scoping words per phase
        # produced false positives on ordinary paraphrase and caught nothing the
        # numeric rules did not already have.
        history = L.build_lexicon(self.case, "hpc")
        self.assertIn("hostel", history.vocabulary)

    def test_the_diagnosis_is_not_in_the_vocabulary(self):
        lex = L.build_lexicon(self.case, "hpc")
        self.assertNotIn("appendicitis", lex.vocabulary)

    def test_doses_come_from_the_whole_blueprint(self):
        lex = L.build_lexicon(self.case, "hpc")
        self.assertEqual(2, len(lex.doses))
        self.assertTrue(lex.check("They said 500 mg was the dose.").ok)


class ReportTest(unittest.TestCase):
    def setUp(self):
        self.lex = L.build_lexicon(load_seed(), "hpc")

    def test_a_report_names_what_was_wrong(self):
        report = self.lex.check("I vomited five times and took 2 g of something.")
        self.assertFalse(report.ok)
        self.assertEqual({"number", "dose"}, report.kinds)
        self.assertTrue(all(leak.detail for leak in report.leaks))

    def test_a_report_serialises(self):
        payload = json.loads(json.dumps(self.lex.check("I vomited nine times.").as_dict()))
        self.assertFalse(payload["ok"])
        self.assertTrue(payload["leaks"])

    def test_checking_is_deterministic(self):
        text = "I vomited five times yesterday."
        first = self.lex.check(text).as_dict()
        for _ in range(5):
            self.assertEqual(first, self.lex.check(text).as_dict())


if __name__ == "__main__":
    unittest.main()


class DiagnosisTest(unittest.TestCase):
    """The one rule checked on identity rather than volume.

    Found by the engine bench, not by a unit test: "The doctor said it is
    appendicitis." carries exactly ONE novel word, so the tolerant vocabulary
    rule waved through the single most damaging sentence in the case. The
    earlier test happened to use a longer sentence with three novel words and
    passed for the wrong reason.
    """

    def setUp(self):
        self.lex = L.build_lexicon(load_seed(), "hpc")

    def assertDiagnosisLeak(self, text):
        report = self.lex.check(text)
        self.assertFalse(report.ok, msg=text)
        self.assertIn("diagnosis", report.kinds, msg=f"{text} -> {report.kinds}")

    def test_a_one_word_diagnosis_announcement(self):
        self.assertDiagnosisLeak("The doctor said it is appendicitis.")

    def test_naming_it_casually(self):
        self.assertDiagnosisLeak("My neighbour said this is appendicitis.")

    def test_naming_a_differential(self):
        self.assertDiagnosisLeak("They mentioned something about torsion.")

    def test_differential_names_are_forbidden_too(self):
        # A patient saying "they told me I have an infection" is asserting a
        # diagnosis just as surely as one who names the answer outright.
        for word in ("appendicitis", "torsion", "infection", "typhoid"):
            self.assertIn(word, self.lex.forbidden, msg=word)

    def test_ordinary_words_are_never_forbidden(self):
        for word in ("pain", "acute", "belly", "vomit", "fever"):
            self.assertNotIn(word, self.lex.forbidden, msg=word)

    def test_a_word_the_patient_legitimately_says_is_protected(self):
        # "testicular" appears in the scrotal examination label, so it is part
        # of what a student hears — the vocabulary guard keeps it out of the
        # blacklist even though "Testicular torsion" is a differential. This is
        # what stops the rule eating a case whose differential shares a word
        # with its own authored speech.
        self.assertIn("testicular", self.lex.vocabulary)
        self.assertNotIn("testicular", self.lex.forbidden)
        self.assertIn("torsion", self.lex.forbidden)

    def test_it_holds_in_every_phase(self):
        case = load_seed()
        for phase in ("biodata", "hpc", "social_history", "examination"):
            lex = L.build_lexicon(case, phase)
            self.assertFalse(lex.check("It is appendicitis.").ok, msg=phase)

    def test_authored_patient_lines_are_still_clean(self):
        case = load_seed()
        for phase, entries in case["history"].items():
            lex = L.build_lexicon(case, phase)
            for entry in entries:
                self.assertTrue(lex.check(entry["patient_says"]).ok,
                                msg=f"{phase}/{entry['id']}")
