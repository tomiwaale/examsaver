"""
Blueprint schema and validator.

The validator is the only thing standing between an AI-drafted case and a
medical student, so these tests are mostly about what it REFUSES. Each one
takes the known-good seed case and breaks exactly one thing, which is also how
the validator gets exercised against a realistic document rather than a
minimal stub that happens to satisfy the rules.
"""
import copy
import json
import os
import unittest

from app.services.case_engine import blueprint as bp


SEED_PATH = os.path.join(
    os.path.dirname(__file__), "..", "..", "supabase", "seed", "clinical_cases",
    "acute_appendicitis_01.json",
)


def load_seed() -> dict:
    with open(SEED_PATH, encoding="utf-8") as fh:
        return json.load(fh)


def rubric_item(case: dict, item_id: str) -> dict:
    return next(i for i in case["scoring"]["items"] if i["id"] == item_id)


def rules_of(issues) -> set:
    return {i.rule for i in issues}


class SeedCaseTest(unittest.TestCase):
    """The shipped case must validate clean. If it does not, nothing else matters."""

    def setUp(self):
        self.case = load_seed()

    def test_seed_case_validates_with_no_errors_or_warnings(self):
        result = bp.validate_blueprint(self.case)
        self.assertTrue(
            result.ok,
            msg="Seed case failed validation: "
            + "; ".join(f"[{e.rule}] {e.path}: {e.message}" for e in result.errors),
        )
        self.assertEqual([], result.errors)
        self.assertEqual([], result.warnings)

    def test_seed_case_declares_the_current_versions(self):
        result = bp.validate_blueprint(self.case)
        self.assertEqual(bp.BLUEPRINT_VERSION, result.blueprint_version)
        self.assertEqual(bp.VALIDATOR_VERSION, result.validator_version)

    def test_phase_weights_sum_to_one(self):
        self.assertAlmostEqual(
            1.0, sum(self.case["scoring"]["phase_weights"].values()), places=6
        )

    def test_every_required_biodata_field_is_present(self):
        for field in bp.REQUIRED_BIODATA_FIELDS:
            self.assertIn(field, self.case["patient"]["biodata"])

    def test_the_scrotal_examination_is_a_critical_item(self):
        # The case is a young man with right iliac fossa pain. Missing a
        # testicular torsion is the failure this case exists to teach.
        self.assertIn("exam_scrotum", self.case["scoring"]["critical_items"])


class EnvelopeValidationTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()

    def test_non_dict_blueprint_is_rejected_without_raising(self):
        for value in ("a string", [], 7, None):
            result = bp.validate_blueprint(value)
            self.assertFalse(result.ok)
            self.assertIn("V1", rules_of(result.errors))

    def test_missing_blueprint_version_is_an_error(self):
        del self.case["blueprint_version"]
        result = bp.validate_blueprint(self.case)
        self.assertIn("V2", rules_of(result.errors))

    def test_future_blueprint_version_is_an_error(self):
        # A server must refuse a document written for a newer schema rather than
        # silently ignoring the parts it does not understand.
        self.case["blueprint_version"] = bp.BLUEPRINT_VERSION + 1
        result = bp.validate_blueprint(self.case)
        self.assertIn("V2", rules_of(result.errors))

    def test_bad_slug_is_an_error(self):
        for slug in ("Acute Appendicitis", "acute_appendicitis", "-leading", ""):
            self.case["slug"] = slug
            result = bp.validate_blueprint(self.case)
            self.assertIn("V3", rules_of(result.errors), msg=f"slug={slug!r}")

    def test_unknown_department_is_an_error(self):
        self.case["department"] = "paediatrics"
        result = bp.validate_blueprint(self.case)
        self.assertIn("V4", rules_of(result.errors))

    def test_missing_diagnosis_is_an_error(self):
        self.case["truth"]["diagnosis"] = "  "
        result = bp.validate_blueprint(self.case)
        self.assertIn("V6", rules_of(result.errors))


class BiodataValidationTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()

    def test_missing_tribe_is_an_error(self):
        # Tribe and religion are the two fields a model trained on Western
        # clerking will quietly drop, and they are marked in Nigerian finals.
        del self.case["patient"]["biodata"]["tribe"]
        result = bp.validate_blueprint(self.case)
        self.assertIn("V9", rules_of(result.errors))

    def test_missing_religion_is_an_error(self):
        del self.case["patient"]["biodata"]["religion"]
        result = bp.validate_blueprint(self.case)
        self.assertIn("V9", rules_of(result.errors))

    def test_every_required_field_is_individually_enforced(self):
        for field in bp.REQUIRED_BIODATA_FIELDS:
            case = copy.deepcopy(self.case)
            del case["patient"]["biodata"][field]
            result = bp.validate_blueprint(case)
            self.assertIn("V9", rules_of(result.errors), msg=f"field={field}")

    def test_biodata_field_without_patient_says_is_an_error(self):
        del self.case["patient"]["biodata"]["age"]["patient_says"]
        result = bp.validate_blueprint(self.case)
        self.assertIn("V10", rules_of(result.errors))


class HistoryValidationTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()

    def test_history_fact_without_patient_says_is_an_error(self):
        # patient_says is the fallback when the leak check rejects a rendered
        # turn. Without it there is nothing safe to say.
        self.case["history"]["hpc"][0].pop("patient_says")
        result = bp.validate_blueprint(self.case)
        self.assertIn("V14", rules_of(result.errors))

    def test_history_fact_without_a_cue_is_an_error(self):
        self.case["history"]["hpc"][0]["cue"] = []
        result = bp.validate_blueprint(self.case)
        self.assertIn("V14", rules_of(result.errors))

    def test_history_fact_without_an_id_is_an_error(self):
        self.case["history"]["hpc"][0]["id"] = "Not A Valid Id"
        result = bp.validate_blueprint(self.case)
        self.assertIn("V14", rules_of(result.errors))

    def test_absent_history_phase_is_a_warning_not_an_error(self):
        # A case may legitimately have nothing in a phase. It should not block
        # publication; the reviewer decides.
        del self.case["history"]["family_history"]
        result = bp.validate_blueprint(self.case)
        self.assertNotIn("V13", rules_of(result.errors))
        self.assertIn("V13", rules_of(result.warnings))

    def test_empty_history_phase_is_an_error(self):
        # Present but empty is a different thing: it is an unfinished edit.
        self.case["history"]["family_history"] = []
        result = bp.validate_blueprint(self.case)
        self.assertIn("V13", rules_of(result.errors))


class ExaminationValidationTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()

    def test_examination_entry_without_a_finding_is_an_error(self):
        # Findings are returned verbatim with no model call, so an absent one
        # has nothing to fall back to.
        self.case["examination"]["systems"]["abdomen"][0]["finding"] = ""
        result = bp.validate_blueprint(self.case)
        self.assertIn("V18", rules_of(result.errors))

    def test_missing_general_examination_is_an_error(self):
        self.case["examination"]["general"] = []
        result = bp.validate_blueprint(self.case)
        self.assertIn("V16", rules_of(result.errors))

    def test_examination_entry_without_a_label_is_an_error(self):
        # The label is what the picker shows; without it the item is unreachable.
        self.case["examination"]["general"][0]["label"] = "   "
        result = bp.validate_blueprint(self.case)
        self.assertIn("V18", rules_of(result.errors))


class InvestigationValidationTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()

    def test_investigation_without_a_result_is_an_error(self):
        self.case["investigations"][0]["result"] = ""
        result = bp.validate_blueprint(self.case)
        self.assertIn("V21", rules_of(result.errors))

    def test_investigation_without_availability_is_an_error(self):
        # Without availability the consultant cannot ask the resource question,
        # which is half of what makes the case Nigerian rather than generic.
        del self.case["investigations"][0]["availability"]
        result = bp.validate_blueprint(self.case)
        self.assertIn("V22", rules_of(result.errors))

    def test_unknown_availability_level_is_an_error(self):
        self.case["investigations"][0]["availability"] = "sometimes"
        result = bp.validate_blueprint(self.case)
        self.assertIn("V22", rules_of(result.errors))

    def test_investigation_without_cost_is_only_a_warning(self):
        del self.case["investigations"][0]["cost_naira"]
        result = bp.validate_blueprint(self.case)
        self.assertNotIn("V23", rules_of(result.errors))
        self.assertIn("V23", rules_of(result.warnings))

    def test_case_with_no_indicated_investigation_is_an_error(self):
        # If nothing is indicated there is no correct answer to find.
        for inv in self.case["investigations"]:
            inv["indicated"] = False
        result = bp.validate_blueprint(self.case)
        self.assertIn("V24", rules_of(result.errors))


class ScoringValidationTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()

    def test_phase_weights_that_do_not_sum_to_one_are_an_error(self):
        self.case["scoring"]["phase_weights"]["hpc"] = 0.5
        result = bp.validate_blueprint(self.case)
        self.assertIn("V33", rules_of(result.errors))

    def test_unknown_phase_in_weights_is_an_error(self):
        weights = self.case["scoring"]["phase_weights"]
        weights["bedside_manner"] = weights.pop("viva")
        result = bp.validate_blueprint(self.case)
        self.assertIn("V32", rules_of(result.errors))

    def test_duplicate_rubric_item_id_is_an_error(self):
        items = self.case["scoring"]["items"]
        items.append(copy.deepcopy(items[0]))
        result = bp.validate_blueprint(self.case)
        self.assertIn("V35", rules_of(result.errors))

    def test_unknown_item_kind_is_an_error(self):
        rubric_item(self.case, "ask_onset")["kind"] = "nice_to_have"
        result = bp.validate_blueprint(self.case)
        self.assertIn("V36", rules_of(result.errors))

    def test_item_in_a_phase_with_no_weight_is_an_error(self):
        # Otherwise the item silently can never score.
        del self.case["scoring"]["phase_weights"]["viva"]
        self.case["scoring"]["phase_weights"]["hpc"] += 0.04
        result = bp.validate_blueprint(self.case)
        self.assertIn("V37", rules_of(result.errors))

    def test_earning_item_without_a_positive_weight_is_an_error(self):
        rubric_item(self.case, "ask_onset")["weight"] = 0
        result = bp.validate_blueprint(self.case)
        self.assertIn("V39", rules_of(result.errors))

    def test_penalty_item_without_a_positive_penalty_weight_is_an_error(self):
        rubric_item(self.case, "request_ct_abdomen")["penalty_weight"] = 0
        result = bp.validate_blueprint(self.case)
        self.assertIn("V38", rules_of(result.errors))

    def test_judged_item_without_accept_if_is_an_error(self):
        # The judge rules against phrasings a doctor wrote, never against its own
        # opinion of the answer. No phrasings, no judgement.
        rubric_item(self.case, "management_plan")["accept_if"] = []
        result = bp.validate_blueprint(self.case)
        self.assertIn("V40", rules_of(result.errors))

    def test_critical_item_must_exist(self):
        self.case["scoring"]["critical_items"].append("exam_fundoscopy")
        result = bp.validate_blueprint(self.case)
        self.assertIn("V41", rules_of(result.errors))

    def test_critical_item_must_be_earnable(self):
        # Marking a penalty as critical would cap every student who avoided it.
        self.case["scoring"]["critical_items"].append("request_ct_abdomen")
        result = bp.validate_blueprint(self.case)
        self.assertIn("V42", rules_of(result.errors))

    def test_core_phase_with_no_must_ask_item_is_a_warning(self):
        for item in self.case["scoring"]["items"]:
            if item["phase"] == "drug_history" and item["kind"] == "must_ask":
                item["kind"] = "expected"
        result = bp.validate_blueprint(self.case)
        self.assertIn("V43", rules_of(result.warnings))


class CrossReferenceTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()

    def test_content_referencing_an_unknown_rubric_id_is_an_error(self):
        self.case["history"]["hpc"][0]["rubric_id"] = "ask_something_invented"
        result = bp.validate_blueprint(self.case)
        self.assertIn("V44", rules_of(result.errors))

    def test_duplicate_content_id_is_an_error(self):
        self.case["history"]["hpc"][1]["id"] = self.case["history"]["hpc"][0]["id"]
        result = bp.validate_blueprint(self.case)
        self.assertIn("V45", rules_of(result.errors))

    def test_unreachable_earning_item_is_a_warning(self):
        # A mark nothing the student does can match.
        self.case["scoring"]["items"].append(
            {"id": "ask_the_unaskable", "phase": "hpc", "kind": "must_ask",
             "weight": 2, "label": "Asked something no fact is keyed to"}
        )
        result = bp.validate_blueprint(self.case)
        self.assertIn("V46", rules_of(result.warnings))

    def test_judged_items_are_not_reported_as_unreachable(self):
        # They are satisfied by free text, not by a keyed fact, so V46 must not
        # fire on them or every case would ship with four spurious warnings.
        result = bp.validate_blueprint(self.case)
        messages = " ".join(w.message for w in result.warnings)
        for judged in ("summary_quality", "differential_reasoning", "management_plan"):
            self.assertNotIn(judged, messages)


class DoseExtractionTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()

    def test_real_drug_doses_are_extracted(self):
        doses = bp.extract_doses(self.case)
        normalised = {bp.normalise(d) for d in doses}
        self.assertIn("1 g", normalised)      # ceftriaxone
        self.assertIn("500 mg", normalised)   # metronidazole

    def test_lab_concentrations_are_not_reported_as_doses(self):
        # mmol/L, mg/dL and g/mL are measurements. Reporting them buries the
        # two real doses a reviewer actually has to sign off.
        doses = bp.extract_doses(self.case)
        joined = " ".join(doses)
        self.assertNotIn("mmol", joined)

    def test_rate_per_weight_is_still_a_dose(self):
        found = bp.extract_doses({"plan": "Give 5 mg/kg/day in divided doses."})
        self.assertEqual(1, len(found))
        self.assertIn("mg/kg/day", found[0].replace(" ", ""))

    def test_doses_are_deduplicated_and_in_document_order(self):
        found = bp.extract_doses(
            {"a": "give 1 g stat", "b": "then 500 mg daily", "c": "repeat 1 g"}
        )
        self.assertEqual(["1 g", "500 mg"], found)

    def test_cue_and_id_fields_are_not_scanned(self):
        # Ids and cues are machinery, not clinical text.
        found = bp.extract_doses({"id": "give_500_mg", "cue": ["500 mg"], "text": "none"})
        self.assertEqual([], found)


class DerivedIndexTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()

    def test_cue_index_maps_a_phrase_to_its_content_id(self):
        index = bp.build_cue_index(self.case)
        self.assertEqual("hpc_shift", index[bp.normalise("did the pain move")])
        self.assertEqual("bio_occupation", index[bp.normalise("what do you do")])

    def test_cue_index_normalises_punctuation_and_case(self):
        index = bp.build_cue_index(self.case)
        self.assertIn(bp.normalise("How old are you?"), index)

    def test_first_declaration_wins_for_a_shared_cue(self):
        # Deterministic and visible in document order, rather than depending on
        # dict iteration.
        case = {
            "history": {"hpc": [
                {"id": "first_fact", "cue": ["tell me more"], "patient_says": "a"},
                {"id": "second_fact", "cue": ["tell me more"], "patient_says": "b"},
            ]}
        }
        self.assertEqual("first_fact", bp.build_cue_index(case)[bp.normalise("tell me more")])

    def test_truth_is_never_in_a_phase_section(self):
        # The single most important property of section_for_phase. `truth` holds
        # the diagnosis and the teaching points, and a model handed it will give
        # the case away while trying to be helpful.
        for phase in bp.PHASES:
            section = bp.section_for_phase(self.case, phase)
            self.assertNotIn("truth", section, msg=f"phase={phase}")
            self.assertNotIn(
                "teaching_points", json.dumps(section), msg=f"phase={phase}"
            )

    def test_the_diagnosis_never_reaches_a_clerking_phase(self):
        # The patient renders from these. The consultant legitimately knows the
        # diagnosis; the patient must not.
        clerking = ("biodata", *bp.HISTORY_PHASES, "examination", "investigations")
        for phase in clerking:
            section = json.dumps(bp.section_for_phase(self.case, phase)).lower()
            self.assertNotIn(
                "acute appendicitis", section,
                msg=f"diagnosis leaked into the '{phase}' section",
            )

    def test_the_marking_scheme_never_reaches_a_generating_model(self):
        # accept_if / reject_if are what earns the mark. The consultant streams
        # straight to the student, so a model that can see them can hand them
        # over. Only the judge sees them, and the judge emits verdicts.
        for phase in bp.PHASES:
            section = json.dumps(bp.section_for_phase(self.case, phase))
            for key in bp.MARKING_SCHEME_KEYS:
                self.assertNotIn(key, section, msg=f"{key} leaked into '{phase}'")

    def test_the_consultant_still_gets_the_viva_model_answers(self):
        # A consultant that cannot see the answer cannot correct a wrong one.
        section = bp.section_for_phase(self.case, "viva")
        self.assertTrue(all("model_answer" in q for q in section["viva"]))
        self.assertTrue(all("question" in q for q in section["viva"]))

    def test_judging_section_carries_the_marking_scheme(self):
        judging = bp.judging_section(self.case)
        self.assertTrue(all("accept_if" in q for q in judging["viva"]))
        judged_ids = {i["id"] for i in judging["judged_items"]}
        self.assertIn("management_plan", judged_ids)
        self.assertIn("differential_reasoning", judged_ids)

    def test_judging_section_carries_only_judged_rubric_items(self):
        judging = bp.judging_section(self.case)
        self.assertTrue(all(i["kind"] == "judged" for i in judging["judged_items"]))

    def test_investigation_interpretation_is_withheld_during_the_session(self):
        # "Neutrophil leucocytosis, consistent with acute appendicitis" is the
        # answer. Returning it when the student orders a full blood count ends
        # the case at the first investigation.
        section = bp.section_for_phase(self.case, "investigations")
        for inv in section["investigations"]:
            self.assertNotIn("interpretation", inv)

    def test_investigation_results_are_still_returned(self):
        # Withholding the interpretation must not withhold the result itself.
        section = bp.section_for_phase(self.case, "investigations")
        fbc = next(i for i in section["investigations"] if i["id"] == "inv_fbc")
        self.assertIn("14.2", fbc["result"])
        self.assertEqual("routine", fbc["availability"])

    def test_debrief_section_releases_what_the_session_held_back(self):
        debrief = bp.debrief_section(self.case)
        self.assertEqual("Acute appendicitis", debrief["truth"]["diagnosis"])
        self.assertIn("acute appendicitis", debrief["interpretations"]["inv_fbc"].lower())
        self.assertTrue(debrief["truth"]["teaching_points"])

    def test_debrief_section_still_withholds_the_marking_scheme(self):
        # The report shows the student what the answer was, not what phrasing
        # would have earned the mark.
        rendered = json.dumps(bp.debrief_section(self.case))
        for key in bp.MARKING_SCHEME_KEYS:
            self.assertNotIn(key, rendered)

    def test_section_for_phase_returns_only_that_phase(self):
        section = bp.section_for_phase(self.case, "drug_history")
        self.assertEqual({"drug_history"}, set(section))

    def test_fact_universe_contains_the_patients_words_for_that_phase(self):
        universe = bp.fact_universe(self.case, "drug_history")
        joined = " ".join(universe)
        self.assertIn("flagyl", joined.lower())
        self.assertNotIn("Rovsing", joined)

    def test_fact_universe_excludes_cues_and_ids(self):
        # Cues are how a question is recognised, not something the patient says.
        universe = bp.fact_universe(self.case, "hpc")
        self.assertNotIn("did the pain move", [u.lower() for u in universe])

    def test_unknown_phase_yields_an_empty_section(self):
        self.assertEqual({}, bp.section_for_phase(self.case, "not_a_phase"))


class RubricIndexTest(unittest.TestCase):
    def setUp(self):
        self.case = load_seed()
        self.rubric = bp.rubric_index(self.case)

    def test_every_scoring_item_is_indexed(self):
        self.assertEqual(
            len(self.case["scoring"]["items"]), len(self.rubric.items)
        )

    def test_lookup_by_id(self):
        self.assertEqual("hpc", self.rubric.phase_of("ask_pain_shift"))
        self.assertEqual("must_ask", self.rubric.kind("ask_pain_shift"))
        self.assertIn("migration", self.rubric.label("ask_pain_shift").lower())

    def test_label_falls_back_to_the_id(self):
        self.assertEqual("no_such_item", self.rubric.label("no_such_item"))

    def test_penalty_weight_is_returned_negative(self):
        # So a caller can sum weights without branching on kind.
        self.assertEqual(-3.0, self.rubric.weight("request_ct_abdomen"))
        self.assertEqual(4.0, self.rubric.weight("exam_scrotum"))
        self.assertEqual(0.0, self.rubric.weight("no_such_item"))

    def test_critical_items_are_exposed(self):
        self.assertTrue(self.rubric.is_critical("exam_scrotum"))
        self.assertFalse(self.rubric.is_critical("ask_religion"))

    def test_grouping_by_kind(self):
        judged_ids = {i["id"] for i in self.rubric.judged}
        self.assertIn("management_plan", judged_ids)
        penalty_ids = {i["id"] for i in self.rubric.penalties}
        self.assertIn("request_ct_abdomen", penalty_ids)
        self.assertIn("discharge_patient", penalty_ids)
        self.assertFalse(judged_ids & penalty_ids)

    # ── The classifier's closed enum ──────────────────────────────────────

    def test_enum_is_scoped_to_one_phase(self):
        ids = self.rubric.ids_for_phase("drug_history")
        self.assertIn("ask_allergies", ids)
        self.assertNotIn("ask_pain_shift", ids)   # hpc
        self.assertNotIn("exam_scrotum", ids)     # examination

    def test_scoping_keeps_the_enum_small(self):
        # The whole point: ~100 ids across the case, ~20 in the phase the
        # student is actually in.
        self.assertGreater(len(self.rubric.all_ids()), 80)
        for phase in ("hpc", "examination", "investigations"):
            self.assertLess(len(self.rubric.ids_for_phase(phase)), 30)

    def test_penalties_are_in_the_enum(self):
        # A penalty nobody can trigger is a penalty that never fires.
        ids = self.rubric.ids_for_phase("investigations")
        self.assertIn("request_ct_abdomen", ids)
        self.assertIn("request_widal", ids)

    def test_judged_items_are_not_in_the_enum(self):
        # They are ruled on by the judge against doctor-written phrasings,
        # never matched from an utterance.
        self.assertNotIn("management_plan", self.rubric.ids_for_phase("management"))
        self.assertNotIn("summary_quality", self.rubric.ids_for_phase("summary"))
        self.assertNotIn("viva_performance", self.rubric.ids_for_phase("viva"))

    def test_enum_is_stable_and_sorted(self):
        # A closed enum that reorders between calls makes cached prompts miss.
        twice = (self.rubric.ids_for_phase("hpc"), self.rubric.ids_for_phase("hpc"))
        self.assertEqual(twice[0], twice[1])
        self.assertEqual(sorted(twice[0]), list(twice[0]))

    def test_every_enum_id_exists_in_the_rubric(self):
        for phase in bp.PHASES:
            for item_id in self.rubric.ids_for_phase(phase):
                self.assertIsNotNone(self.rubric.get(item_id))

    # ── The digest the prompt embeds ──────────────────────────────────────

    def test_digest_carries_only_id_and_label(self):
        # Showing the classifier that one item is worth 4 marks and its
        # neighbour 1 biases it toward the 4, invisibly — both are legal ids.
        for phase in bp.PHASES:
            for row in self.rubric.digest_for_phase(phase):
                self.assertEqual({"id", "label"}, set(row))

    def test_digest_never_leaks_a_weight_or_a_kind(self):
        rendered = json.dumps(
            [self.rubric.digest_for_phase(p) for p in bp.PHASES]
        )
        for forbidden in ("weight", "penalty", "must_ask", "critical", "kind"):
            self.assertNotIn(forbidden, rendered)

    def test_digest_and_enum_describe_the_same_items(self):
        for phase in bp.PHASES:
            digest_ids = tuple(sorted(r["id"] for r in self.rubric.digest_for_phase(phase)))
            self.assertEqual(self.rubric.ids_for_phase(phase), digest_ids)

    # ── Robustness ────────────────────────────────────────────────────────

    def test_malformed_blueprint_yields_an_empty_rubric_rather_than_raising(self):
        # A scorer that explodes here loses a student's whole session; the
        # runtime re-validates at session start and 409s instead.
        for bad in ({}, {"scoring": None}, {"scoring": {"items": "nope"}}):
            rubric = bp.rubric_index(bad)
            self.assertEqual({}, rubric.items)
            self.assertEqual((), rubric.ids_for_phase("hpc"))
            self.assertEqual(100.0, rubric.max_score)

    def test_items_without_a_valid_id_are_dropped(self):
        self.case["scoring"]["items"].append({"id": "Not Valid", "phase": "hpc"})
        rubric = bp.rubric_index(self.case)
        self.assertNotIn("Not Valid", rubric.items)

    def test_critical_ids_that_do_not_exist_are_dropped(self):
        self.case["scoring"]["critical_items"].append("ghost_item")
        rubric = bp.rubric_index(self.case)
        self.assertNotIn("ghost_item", rubric.critical_items)

    def test_phase_weights_and_max_score_are_carried(self):
        self.assertEqual(100.0, self.rubric.max_score)
        self.assertAlmostEqual(0.2, self.rubric.phase_weights["hpc"])
        self.assertAlmostEqual(1.0, sum(self.rubric.phase_weights.values()), places=6)


class NormaliseTest(unittest.TestCase):
    def test_lowercases_strips_punctuation_and_collapses_whitespace(self):
        self.assertEqual("how old are you", bp.normalise("  How OLD, are   you?! "))

    def test_non_string_input_returns_empty(self):
        for value in (None, 7, [], {}):
            self.assertEqual("", bp.normalise(value))


if __name__ == "__main__":
    unittest.main()


class KeytermTest(unittest.TestCase):
    """Vocabulary boosted in the speech recogniser.

    The student speaks, so a word the recogniser mangles is a mark lost for a
    question they actually asked. These tests protect the terms most likely to
    be mangled and the budget that has to hold them.
    """

    def setUp(self):
        self.case = load_seed()
        self.terms = bp.keyterms_for_case(self.case)
        self.lower = {t.lower() for t in self.terms}

    def test_eponyms_are_boosted(self):
        for term in ("rovsing's sign", "psoas sign", "obturator sign"):
            self.assertIn(term, self.lower)

    def test_nigerian_proper_nouns_are_boosted(self):
        # The words a model trained on American English will certainly mangle.
        for term in ("igbo", "enugu", "nsukka", "chinedu", "okeke"):
            self.assertIn(term, self.lower)

    def test_investigation_labels_are_boosted(self):
        # These are spoken aloud to request something, and mishearing one costs
        # a scored item.
        self.assertIn("widal test", self.lower)
        self.assertIn("erect abdominal x-ray", self.lower)

    def test_common_clinical_english_is_not_boosted(self):
        # nova-3-medical knows these; every wasted slot is one a hard word
        # could have had.
        for term in ("patient", "pain", "blood", "normal", "english", "nigerian"):
            self.assertNotIn(term, self.lower)

    def test_dashed_labels_are_reduced_to_what_is_spoken(self):
        # Nobody says "abdomen em-dash inspection".
        self.assertFalse(any("—" in t or "–" in t for t in self.terms))
        self.assertIn("abdomen", self.lower)

    def test_respects_the_hundred_term_cap(self):
        self.assertLessEqual(len(self.terms), 100)

    def test_respects_the_token_budget(self):
        budget = sum(len(t.split()) + t.count("-") + t.count("'") for t in self.terms)
        self.assertLessEqual(budget, 500)

    def test_curated_terms_come_first_and_survive_truncation(self):
        # A reviewer knows "agbo" will be mangled better than any heuristic.
        self.case["asr_keyterms"] = ["agbo", "patent medicine vendor", "flagyl"]
        terms = bp.keyterms_for_case(self.case, limit=5)
        self.assertEqual(["agbo", "patent medicine vendor", "flagyl"], terms[:3])

    def test_terms_are_deduplicated_case_insensitively(self):
        self.assertEqual(len(self.terms), len({t.lower() for t in self.terms}))

    def test_a_tiny_limit_is_honoured(self):
        self.assertEqual(3, len(bp.keyterms_for_case(self.case, limit=3)))

    def test_malformed_blueprint_yields_no_terms_rather_than_raising(self):
        for bad in ({}, {"investigations": "nope"}, {"examination": None}):
            self.assertEqual([], bp.keyterms_for_case(bad))


class SpokenCueTest(unittest.TestCase):
    """Cues on every surface the student speaks to.

    The session is fully conversational: examination manoeuvres and
    investigations are REQUESTED out loud, not tapped. A surface with no cues
    can only reach the classifier, and a request it mishears is a scored item
    silently lost — the worst failure mode this feature has.
    """

    def setUp(self):
        self.case = load_seed()

    def test_examination_entry_without_cues_is_an_error(self):
        self.case["examination"]["general"][0]["cue"] = []
        self.assertIn("V48", rules_of(bp.validate_blueprint(self.case).errors))

    def test_investigation_without_cues_is_an_error(self):
        del self.case["investigations"][0]["cue"]
        self.assertIn("V49", rules_of(bp.validate_blueprint(self.case).errors))

    def test_every_examination_entry_in_the_seed_case_has_cues(self):
        exam = self.case["examination"]
        groups = [exam["general"]] + list(exam["systems"].values())
        for group in groups:
            for item in group:
                self.assertTrue(item.get("cue"), msg=item["id"])

    def test_spoken_abbreviations_resolve(self):
        # How a student actually says it under pressure, not the formal label.
        index = bp.build_cue_index(self.case)
        for phrase, expected in [
            ("f b c", "inv_fbc"),
            ("c t scan", "inv_ct"),
            ("group and save", "inv_gxm"),
            ("d r e", "ex_dre"),
            ("m p", "inv_mp"),
        ]:
            self.assertEqual(expected, index.get(bp.normalise(phrase)), msg=phrase)

    def test_the_critical_manoeuvre_has_several_spoken_forms(self):
        # Missing the scrotal exam caps the outcome, so the cue list for it
        # must be generous — a student who asked and was not heard is the one
        # failure we cannot allow.
        entry = next(e for e in self.case["examination"]["systems"]["genitourinary"]
                     if e["id"] == "ex_scrotum")
        self.assertGreaterEqual(len(entry["cue"]), 4)
        index = bp.build_cue_index(self.case)
        for phrase in ("examine the scrotum", "check the testes",
                       "testicular examination", "examine the testicles"):
            self.assertEqual("ex_scrotum", index.get(bp.normalise(phrase)), msg=phrase)

    def test_malformed_asr_keyterms_is_an_error(self):
        self.case["asr_keyterms"] = ["ok", ""]
        self.assertIn("V50", rules_of(bp.validate_blueprint(self.case).errors))

    def test_curated_keyterms_are_carried_into_the_recogniser_list(self):
        terms = [t.lower() for t in bp.keyterms_for_case(self.case)]
        for term in ("agbo", "flagyl", "patent medicine vendor"):
            self.assertIn(term, terms)
