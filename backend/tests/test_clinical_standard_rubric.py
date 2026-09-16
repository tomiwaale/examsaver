"""
The shared Nigerian clerking proforma.

It exists because the boilerplate — eleven bio-data fields, the systemic review,
the past/drug/family/social headings, the general survey — is identical in every
case and was being retyped each time. The tests guard the two properties that
make it safe: the case always wins, and the merge produces something the
validator accepts.
"""
import copy
import json
import os
import unittest

from app.services.case_engine import standard_rubric as SR
from app.services.case_engine.blueprint import rubric_index, validate_blueprint

SEED = os.path.join(os.path.dirname(__file__), "..", "..", "supabase", "seed",
                    "clinical_cases")


def load(name):
    with open(os.path.join(SEED, name), encoding="utf-8") as fh:
        return json.load(fh)


class MergeTest(unittest.TestCase):
    def setUp(self):
        self.compact = load("sickle_cell_crisis_01.compact.json")

    def test_a_compact_case_expands_to_a_valid_blueprint(self):
        result = validate_blueprint(SR.merge_standard(self.compact))
        self.assertTrue(result.ok, msg="; ".join(
            f"[{e.rule}] {e.path}: {e.message}" for e in result.errors))
        self.assertEqual([], result.warnings)

    def test_the_expansion_is_an_order_of_magnitude(self):
        compact = json.dumps(self.compact, indent=2).count("\n")
        full = json.dumps(SR.merge_standard(self.compact), indent=2).count("\n")
        self.assertGreater(full, compact * 1.5)

    def test_every_boilerplate_rubric_item_is_generated(self):
        rubric = rubric_index(SR.merge_standard(self.compact))
        for item_id in SR.boilerplate_ids():
            self.assertIn(item_id, rubric.items, msg=item_id)

    def test_answers_become_content_with_standard_cues(self):
        full = SR.merge_standard(self.compact)
        herbal = next(e for e in full["history"]["drug_history"]
                      if e["id"] == "dh_herbal")
        self.assertIn("agbo", herbal["patient_says"])
        self.assertIn("agbo", herbal["cue"])

    def test_a_slot_with_no_answer_yields_a_rubric_item_but_no_content(self):
        # The mark still exists — the student can be told they did not ask —
        # but the patient has nothing to say, so no entry is invented.
        compact = copy.deepcopy(self.compact)
        del compact["standard"]["social_history"]["sexual"]
        full = SR.merge_standard(compact)
        ids = {e["id"] for e in full["history"]["social_history"]}
        self.assertNotIn("sh_sexual", ids)
        self.assertIn("ask_sexual_history", rubric_index(full).items)

    def test_the_merge_is_pure(self):
        before = json.dumps(self.compact, sort_keys=True)
        SR.merge_standard(self.compact)
        self.assertEqual(before, json.dumps(self.compact, sort_keys=True))

    def test_the_standard_version_is_recorded(self):
        # So "which proforma was this case marked against" survives a change
        # to this file.
        self.assertEqual(SR.STANDARD_VERSION,
                         SR.merge_standard(self.compact)["standard_version"])


class CaseAlwaysWinsTest(unittest.TestCase):
    def setUp(self):
        self.compact = load("sickle_cell_crisis_01.compact.json")

    def test_an_authored_rubric_item_is_not_overwritten(self):
        compact = copy.deepcopy(self.compact)
        compact["scoring"]["items"].append(
            {"id": "ask_genotype", "phase": "past_history", "kind": "must_ask",
             "weight": 9, "label": "Asked the genotype (this case cares a lot)"})
        rubric = rubric_index(SR.merge_standard(compact))
        self.assertEqual(9, rubric.weight("ask_genotype"))

    def test_authored_content_is_not_overwritten(self):
        # A paediatric case that needs different bio-data cues just writes them.
        compact = copy.deepcopy(self.compact)
        compact.setdefault("patient", {}).setdefault("biodata", {})["age"] = {
            "id": "bio_age", "rubric_id": "ask_age", "cue": ["how old is she"],
            "patient_says": "She is three."}
        full = SR.merge_standard(compact)
        self.assertEqual(["how old is she"], full["patient"]["biodata"]["age"]["cue"])

    def test_authored_phase_weights_are_kept(self):
        compact = copy.deepcopy(self.compact)
        weights = full_weights = {p: (0.5 if p == "hpc" else 0.5 / 13)
                                  for p in SR.DEFAULT_PHASE_WEIGHTS}
        compact["scoring"]["phase_weights"] = weights
        self.assertEqual(weights,
                         SR.merge_standard(compact)["scoring"]["phase_weights"])

    def test_defaults_are_supplied_only_when_absent(self):
        compact = copy.deepcopy(self.compact)
        compact["scoring"].pop("phase_weights")
        self.assertEqual(SR.DEFAULT_PHASE_WEIGHTS,
                         SR.merge_standard(compact)["scoring"]["phase_weights"])


class ProformaContentTest(unittest.TestCase):
    """What the proforma must contain to be Nigerian rather than generic."""

    def test_the_locally_expected_probes_are_present(self):
        ids = SR.boilerplate_ids()
        for item_id in ("ask_tribe", "ask_religion", "ask_genotype",
                        "ask_retroviral_status", "ask_tb_contact",
                        "ask_herbal_use", "ask_who_pays"):
            self.assertIn(item_id, ids, msg=item_id)

    def test_herbal_use_reaches_the_local_words(self):
        self.assertIn("agbo", SR.HISTORY["drug_history"]["herbal"]["cue"])

    def test_ice_and_safety_netting_are_scored(self):
        ids = {c["id"] for c in SR.COMMUNICATION}
        self.assertIn("comm_ice", ids)
        self.assertIn("comm_safety_net", ids)

    def test_ice_and_safety_netting_are_judged_not_cue_matched(self):
        # "Did they explore what the patient is worried about" is not a phrase
        # you can enumerate.
        for item_id in ("comm_ice", "comm_safety_net"):
            spec = next(c for c in SR.COMMUNICATION if c["id"] == item_id)
            self.assertEqual("judged", spec["kind"])
            self.assertTrue(spec["accept_if"])

    def test_the_general_survey_follows_the_taught_drill(self):
        for slot in ("pallor", "jaundice", "cyanosis", "clubbing",
                     "lymph_nodes", "oedema", "hydration", "vitals"):
            self.assertIn(slot, SR.GENERAL_EXAM, msg=slot)

    def test_default_weights_sum_to_one(self):
        self.assertAlmostEqual(1.0, sum(SR.DEFAULT_PHASE_WEIGHTS.values()), places=6)


class SecondCaseTest(unittest.TestCase):
    """The expanded sickle cell case, as it will actually be published."""

    def setUp(self):
        self.case = load("sickle_cell_crisis_01.json")

    def test_it_validates(self):
        result = validate_blueprint(self.case)
        self.assertTrue(result.ok, msg="; ".join(
            f"[{e.rule}] {e.message}" for e in result.errors))

    def test_it_is_a_medicine_case(self):
        # The library was surgery-only.
        self.assertEqual("medicine", self.case["department"])

    def test_the_precipitant_is_critical(self):
        # Treating the crisis without finding the trigger means she is back in
        # a week. That is the lesson the case exists to teach.
        self.assertIn("ask_precipitant", self.case["scoring"]["critical_items"])

    def test_undertreating_pain_is_penalised(self):
        rubric = rubric_index(self.case)
        self.assertEqual("harmful", rubric.kind("undertreat_pain"))


if __name__ == "__main__":
    unittest.main()
