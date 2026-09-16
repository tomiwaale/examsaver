"""
The Nigerian clerking proforma, shared by every case.

THE PROBLEM THIS SOLVES. The appendicitis blueprint is ~2,000 lines, and most of
it is not about appendicitis. Every case must author the same eleven bio-data
fields, the same systemic review, the same past/drug/family/social headings, the
same general survey — with the same cues, the same rubric items and the same
weights. That is why we have one case. A comparable simulator has 246, because a
case there is a thirty-line object; the price they pay is that 243 of the 246
fall back to a generic rubric that grades little more than the diagnosis.

Neither end of that trade is right. The boilerplate should be shared AND the
marking should stay specific — so the standard proforma lives here, supplying
the rubric items and the CUES, while each case supplies only the ANSWERS. The
question "what is your genotype?" is identical in every case; "AA" is not.

WHEN THE MERGE HAPPENS: at publish time, never at load. A published revision is
immutable and a session pins it, which is what stops a republished case moving
the mark scheme under a student halfway through. If the standard proforma were
applied at load, editing this file would silently re-mark every session in
flight. So `merge_standard` runs once, the expanded blueprint is what gets
frozen into the revision, and `STANDARD_VERSION` is recorded alongside it.

THE CASE ALWAYS WINS. Anything a case authors for itself is left untouched — a
paediatric case that needs different bio-data cues just writes them.
"""
from __future__ import annotations

from copy import deepcopy
from typing import Any

# Bumped when items, cues or weights change. Stored on the revision so "which
# proforma was this case marked against" stays answerable.
STANDARD_VERSION = 1

# ── Bio-data ──────────────────────────────────────────────────────────────────
#
# Tribe, religion and occupation are here because they are marked in Nigerian
# finals and a model left to its own judgement drops the first two as
# inappropriate. Eleven fields, identical in every case, previously retyped
# every time.

BIODATA: dict[str, dict] = {
    "name": {"id": "bio_name", "rubric_id": "ask_name", "weight": 1,
             "kind": "expected", "label": "Asked the patient's name",
             "cue": ["what is your name", "your name", "may i know your name",
                     "who am i speaking to", "can i have your name"]},
    "age": {"id": "bio_age", "rubric_id": "ask_age", "weight": 2,
            "kind": "must_ask", "label": "Asked the patient's age",
            "cue": ["how old are you", "your age", "what is your age",
                    "when were you born"]},
    "sex": {"id": "bio_sex", "rubric_id": "ask_sex", "weight": 1,
            "kind": "expected", "label": "Established sex",
            "cue": ["your sex", "your gender", "are you male", "are you female"]},
    "tribe": {"id": "bio_tribe", "rubric_id": "ask_tribe", "weight": 1,
              "kind": "expected", "label": "Asked tribe or state of origin",
              "cue": ["what tribe", "your tribe", "where are you from",
                      "your ethnic group", "what state are you from",
                      "what is your state of origin"]},
    "religion": {"id": "bio_religion", "rubric_id": "ask_religion", "weight": 1,
                 "kind": "expected", "label": "Asked religion",
                 "cue": ["your religion", "what religion", "are you a christian",
                         "are you a muslim", "do you go to church"]},
    "marital_status": {"id": "bio_marital", "rubric_id": "ask_marital_status",
                       "weight": 1, "kind": "expected", "label": "Asked marital status",
                       "cue": ["are you married", "your marital status",
                               "do you have a wife", "do you have a husband",
                               "any children"]},
    "occupation": {"id": "bio_occupation", "rubric_id": "ask_occupation", "weight": 2,
                   "kind": "must_ask", "label": "Asked occupation",
                   "cue": ["what do you do", "your occupation", "your work",
                           "do you work", "are you a student", "what is your job"]},
    "residence": {"id": "bio_residence", "rubric_id": "ask_residence", "weight": 1,
                  "kind": "expected", "label": "Asked place of residence",
                  "cue": ["where do you live", "your address", "where do you stay",
                          "your residence"]},
    "date_of_admission": {"id": "bio_admission", "rubric_id": "ask_admission_date",
                          "weight": 1, "kind": "expected",
                          "label": "Established date of admission",
                          "cue": ["when were you admitted",
                                  "when did you come to the hospital",
                                  "how long have you been here"]},
    "informant": {"id": "bio_informant", "rubric_id": "ask_informant", "weight": 1,
                  "kind": "expected", "label": "Established the informant",
                  "cue": ["who is giving the history", "are you the one telling me",
                          "who brought you"]},
    "reliability": {"id": "bio_reliability", "rubric_id": "ask_reliability",
                    "weight": 1, "kind": "bonus",
                    "label": "Commented on reliability of the history",
                    "cue": ["do you remember clearly", "are you sure of the dates",
                            "how well do you recall"]},
}

# ── History headings ──────────────────────────────────────────────────────────
#
# Keyed by phase, then by the slot a case fills in with an answer.

HISTORY: dict[str, dict[str, dict]] = {
    "systemic_review": {
        "cvs": {"id": "sr_cvs", "rubric_id": "review_cvs", "weight": 1,
                "kind": "expected", "label": "Reviewed the cardiovascular system",
                "cue": ["chest pain", "palpitations", "shortness of breath",
                        "leg swelling", "any cardiovascular symptoms",
                        "any chest pain or palpitations"]},
        "respiratory": {"id": "sr_resp", "rubric_id": "review_respiratory", "weight": 1,
                        "kind": "expected", "label": "Reviewed the respiratory system",
                        "cue": ["any cough", "difficulty breathing", "sputum",
                                "any respiratory symptoms",
                                "any cough or chest problem"]},
        "cns": {"id": "sr_cns", "rubric_id": "review_cns", "weight": 1,
                "kind": "expected", "label": "Reviewed the nervous system",
                "cue": ["headache", "dizziness", "any fits", "convulsion",
                        "weakness of limbs", "any nervous system symptoms"]},
        "git": {"id": "sr_git", "rubric_id": "review_git", "weight": 1,
                "kind": "expected", "label": "Reviewed the gastrointestinal system",
                "cue": ["any abdominal pain", "your appetite", "any vomiting",
                        "bowel habit", "any gastrointestinal symptoms"]},
        "gus": {"id": "sr_gus", "rubric_id": "review_gus", "weight": 1,
                "kind": "expected", "label": "Reviewed the genitourinary system",
                "cue": ["passing urine", "any urinary symptoms", "burning sensation",
                        "frequency of urine"]},
        "musculoskeletal": {"id": "sr_msk", "rubric_id": "review_musculoskeletal",
                            "weight": 1, "kind": "expected",
                            "label": "Reviewed the musculoskeletal system",
                            "cue": ["joint pain", "back pain", "muscle pain",
                                    "any musculoskeletal symptoms"]},
    },
    "past_history": {
        "admissions": {"id": "ph_admissions", "rubric_id": "ask_past_admissions",
                       "weight": 2, "kind": "must_ask",
                       "label": "Asked about previous admissions",
                       "cue": ["been admitted before", "any previous admission",
                               "hospitalised before", "past medical history"]},
        "surgery": {"id": "ph_surgery", "rubric_id": "ask_past_surgery", "weight": 2,
                    "kind": "must_ask", "label": "Asked about previous surgery",
                    "cue": ["any surgery", "any operation", "have you been operated",
                            "past surgical history"]},
        "transfusion": {"id": "ph_transfusion", "rubric_id": "ask_transfusion",
                        "weight": 1, "kind": "expected",
                        "label": "Asked about blood transfusion",
                        "cue": ["blood transfusion", "have you received blood",
                                "been transfused"]},
        "chronic": {"id": "ph_chronic", "rubric_id": "ask_chronic_illness", "weight": 2,
                    "kind": "must_ask", "label": "Asked about known chronic illness",
                    "cue": ["do you have diabetes or hypertension", "are you diabetic",
                            "any known chronic illness", "do you have high blood pressure",
                            "any known illness", "do you have asthma or ulcer"]},
        # Genotype, TB contact and retroviral status are the locally expected
        # probes. A proforma written elsewhere would not have them.
        "genotype": {"id": "ph_genotype", "rubric_id": "ask_genotype", "weight": 1,
                     "kind": "expected", "label": "Asked the genotype",
                     "cue": ["your genotype", "sickle cell",
                             "do you know your genotype", "ss or aa"]},
        "tb_contact": {"id": "ph_tb_contact", "rubric_id": "ask_tb_contact", "weight": 1,
                       "kind": "expected", "label": "Asked about tuberculosis contact",
                       "cue": ["tuberculosis", "tb contact", "anyone coughing at home",
                               "any chronic cough at home"]},
        "retroviral": {"id": "ph_retroviral", "rubric_id": "ask_retroviral_status",
                       "weight": 1, "kind": "expected",
                       "label": "Asked about retroviral status",
                       "cue": ["retroviral status", "have you done hiv test",
                               "retroviral screening"]},
    },
    "drug_history": {
        "current": {"id": "dh_current", "rubric_id": "ask_current_medication",
                    "weight": 2, "kind": "must_ask",
                    "label": "Asked about current medication",
                    "cue": ["any drugs", "what medication", "drug history",
                            "are you on any medicine", "taking any tablets",
                            "any medication at the moment"]},
        "nsaid": {"id": "dh_nsaid", "rubric_id": "ask_nsaid_use", "weight": 1,
                  "kind": "expected", "label": "Asked specifically about painkiller use",
                  "cue": ["painkillers", "do you take painkillers often",
                          "any nsaid", "diclofenac", "ibuprofen"]},
        # Herbal and chemist use blunt the signs and delay presentation. Marked,
        # and absent from every Western clerking template.
        "herbal": {"id": "dh_herbal", "rubric_id": "ask_herbal_use", "weight": 2,
                   "kind": "must_ask",
                   "label": "Asked specifically about herbal or traditional medicine",
                   "cue": ["any herbal", "herbal medicine", "native medicine",
                           "traditional medicine", "agbo", "did you take agbo",
                           "any herbal preparation"]},
        "allergy": {"id": "dh_allergy", "rubric_id": "ask_allergies", "weight": 2,
                    "kind": "must_ask", "label": "Asked about drug allergies",
                    "cue": ["any allergy", "allergic to anything",
                            "allergic to any drug", "any drug allergy",
                            "any reaction to drugs"]},
    },
    "family_history": {
        "similar": {"id": "fh_similar", "rubric_id": "ask_family_similar_illness",
                    "weight": 1, "kind": "expected",
                    "label": "Asked about similar illness in the family",
                    "cue": ["anybody in your family", "family history",
                            "similar illness in the family", "anyone at home sick"]},
        "chronic": {"id": "fh_chronic", "rubric_id": "ask_family_chronic_illness",
                    "weight": 1, "kind": "expected",
                    "label": "Asked about chronic illness in the family",
                    "cue": ["any diabetes in the family",
                            "any hypertension in the family",
                            "are your parents alive", "any family illness"]},
    },
    "social_history": {
        "alcohol": {"id": "sh_alcohol", "rubric_id": "ask_alcohol", "weight": 1,
                    "kind": "expected", "label": "Asked about alcohol",
                    "cue": ["do you drink", "any alcohol", "how much do you drink",
                            "do you take beer"]},
        "smoking": {"id": "sh_smoking", "rubric_id": "ask_smoking", "weight": 1,
                    "kind": "expected", "label": "Asked about smoking",
                    "cue": ["do you smoke", "any smoking", "cigarette",
                            "how many sticks"]},
        "living": {"id": "sh_living", "rubric_id": "ask_living_conditions", "weight": 1,
                   "kind": "expected", "label": "Asked about living conditions",
                   "cue": ["how many people at home", "your water supply",
                           "what kind of toilet", "your living conditions"]},
        # Who pays sets up the consultant's resource question, which is half of
        # what makes a case Nigerian rather than generic.
        "payer": {"id": "sh_payer", "rubric_id": "ask_who_pays", "weight": 2,
                  "kind": "must_ask", "label": "Established who is paying for care",
                  "cue": ["who pays", "how will you pay", "do you have insurance",
                          "are you on nhis", "who is paying for your treatment",
                          "who will pay the bills"]},
        "sexual": {"id": "sh_sexual", "rubric_id": "ask_sexual_history", "weight": 1,
                   "kind": "bonus", "label": "Took a sexual history",
                   "cue": ["sexually active", "any sexual history", "any discharge"]},
    },
}

# ── General survey ────────────────────────────────────────────────────────────
#
# The PJCCLOD drill, in the order it is taught and examined.

GENERAL_EXAM: dict[str, dict] = {
    "survey": {"id": "ex_general_survey", "rubric_id": "exam_general_survey",
               "weight": 2, "kind": "must_ask", "label": "Performed a general survey",
               "cue": ["general appearance", "general examination", "general survey",
                       "how does the patient look"]},
    "pallor": {"id": "ex_pallor", "rubric_id": "exam_pallor", "weight": 1,
               "kind": "expected", "label": "Checked for pallor",
               "cue": ["check for pallor", "is he pale", "is she pale", "any pallor",
                       "conjunctiva", "any anaemia"]},
    "jaundice": {"id": "ex_jaundice", "rubric_id": "exam_jaundice", "weight": 1,
                 "kind": "expected", "label": "Checked for jaundice",
                 "cue": ["any jaundice", "check for jaundice", "the sclera",
                         "any icterus"]},
    "cyanosis": {"id": "ex_cyanosis", "rubric_id": "exam_cyanosis", "weight": 1,
                 "kind": "expected", "label": "Checked for cyanosis",
                 "cue": ["any cyanosis", "check for cyanosis"]},
    "clubbing": {"id": "ex_clubbing", "rubric_id": "exam_clubbing", "weight": 1,
                 "kind": "expected", "label": "Checked for clubbing",
                 "cue": ["any clubbing", "check for clubbing", "look at the fingers",
                         "check the nails"]},
    "lymph_nodes": {"id": "ex_lymph", "rubric_id": "exam_lymph_nodes", "weight": 1,
                    "kind": "expected", "label": "Examined the lymph nodes",
                    "cue": ["the lymph nodes", "any lymphadenopathy",
                            "feel for lymph nodes"]},
    "oedema": {"id": "ex_oedema", "rubric_id": "exam_pedal_oedema", "weight": 1,
               "kind": "expected", "label": "Checked for pedal oedema",
               "cue": ["any pedal oedema", "any leg swelling", "check the feet",
                       "any oedema"]},
    "hydration": {"id": "ex_hydration", "rubric_id": "exam_hydration", "weight": 2,
                  "kind": "must_ask", "label": "Assessed hydration",
                  "cue": ["hydration status", "is the patient dehydrated",
                          "check the tongue", "skin turgor"]},
    "vitals": {"id": "ex_vitals", "rubric_id": "exam_vital_signs", "weight": 3,
               "kind": "must_ask", "label": "Took the vital signs",
               "cue": ["vital signs", "the vitals", "temperature", "blood pressure",
                       "pulse rate", "respiratory rate", "the observations"]},
}

# ── Communication, judged ─────────────────────────────────────────────────────
#
# ICE and safety-netting are marked in every OSCE and were missing entirely.
# Judged rather than cue-matched: "did they explore what the patient is worried
# about" is not a phrase you can enumerate.

COMMUNICATION: list[dict] = [
    {"id": "comm_introduction", "phase": "biodata", "kind": "must_ask", "weight": 2,
     "label": "Introduced themselves and sought consent",
     "cue": ["my name is", "i am doctor", "can i ask you some questions",
             "is it alright if i examine you", "i would like to ask you a few questions"]},
    {"id": "comm_ice", "phase": "social_history", "kind": "judged", "weight": 3,
     "label": "Explored the patient's ideas, concerns and expectations",
     "accept_if": [
         "asks what the patient thinks is wrong",
         "asks what the patient is worried about",
         "asks what the patient hopes will be done",
     ],
     "reject_if": ["takes only a symptom checklist with no exploration"]},
    {"id": "comm_safety_net", "phase": "management", "kind": "judged", "weight": 3,
     "label": "Safety-netted before ending the encounter",
     "accept_if": [
         "tells the patient what to watch out for",
         "says when to come back or seek help urgently",
         "checks the patient understood",
     ],
     "reject_if": ["ends without any advice on what happens next"]},
    {"id": "comm_lay_language", "phase": "summary", "kind": "judged", "weight": 2,
     "label": "Spoke in language the patient could understand",
     "accept_if": ["avoids unexplained jargon", "explains any medical term used"],
     "reject_if": ["uses medical jargon the patient plainly did not follow"]},
]

# Sensible defaults a case may override. They sum to 1.0 and are checked by the
# validator either way.
DEFAULT_PHASE_WEIGHTS: dict[str, float] = {
    "biodata": 0.05,
    "presenting_complaint": 0.05,
    "hpc": 0.18,
    "systemic_review": 0.04,
    "past_history": 0.05,
    "drug_history": 0.05,
    "family_history": 0.02,
    "social_history": 0.06,
    "summary": 0.06,
    "examination": 0.15,
    "differential": 0.08,
    "investigations": 0.09,
    "management": 0.08,
    "viva": 0.04,
}


# ── The merge ─────────────────────────────────────────────────────────────────


def merge_standard(blueprint: dict) -> dict:
    """Expand a compact case into a full blueprint.

    A case supplies answers under `standard`; this fills in the ids, cues,
    rubric items and weights around them. Anything the case authored for itself
    is left exactly as written — the case always wins, so a paediatric case that
    needs different bio-data cues simply writes them.

    Pure, and returns a copy: the caller freezes the result into a revision.
    """
    out = deepcopy(blueprint or {})
    answers = out.pop("standard", None) or {}

    scoring = out.setdefault("scoring", {})
    items = scoring.setdefault("items", [])
    existing_rubric = {i.get("id") for i in items if isinstance(i, dict)}

    def add_item(rubric_id: str, phase: str, spec: dict) -> None:
        if rubric_id in existing_rubric:
            return
        item = {"id": rubric_id, "phase": phase, "kind": spec["kind"],
                "label": spec["label"]}
        if spec["kind"] in ("harmful", "wasteful"):
            item["penalty_weight"] = spec["weight"]
        else:
            item["weight"] = spec["weight"]
        for key in ("accept_if", "reject_if"):
            if spec.get(key):
                item[key] = list(spec[key])
        items.append(item)
        existing_rubric.add(rubric_id)

    def content_entry(spec: dict, says: str) -> dict:
        return {"id": spec["id"], "rubric_id": spec["rubric_id"],
                "cue": list(spec["cue"]), "patient_says": says}

    # 1. Bio-data.
    biodata = out.setdefault("patient", {}).setdefault("biodata", {})
    for field, spec in BIODATA.items():
        add_item(spec["rubric_id"], "biodata", spec)
        says = (answers.get("biodata") or {}).get(field)
        if field not in biodata and says:
            biodata[field] = content_entry(spec, says)

    # 2. History headings.
    history = out.setdefault("history", {})
    for phase, slots in HISTORY.items():
        entries = history.setdefault(phase, [])
        have = {e.get("id") for e in entries if isinstance(e, dict)}
        for slot, spec in slots.items():
            add_item(spec["rubric_id"], phase, spec)
            says = (answers.get(phase) or {}).get(slot)
            if spec["id"] not in have and says:
                entries.append(content_entry(spec, says))

    # 3. General survey.
    exam = out.setdefault("examination", {})
    general = exam.setdefault("general", [])
    have_exam = {e.get("id") for e in general if isinstance(e, dict)}
    for slot, spec in GENERAL_EXAM.items():
        add_item(spec["rubric_id"], "examination", spec)
        finding = (answers.get("general_exam") or {}).get(slot)
        if spec["id"] not in have_exam and finding:
            general.append({"id": spec["id"], "rubric_id": spec["rubric_id"],
                            "label": spec["label"].replace("Checked for ", "")
                                                  .replace("Examined the ", ""),
                            "cue": list(spec["cue"]), "finding": finding})

    # 4. Communication. The cue-matched one gets a content entry so it can fire;
    #    the judged ones are rubric-only.
    for spec in COMMUNICATION:
        add_item(spec["id"], spec["phase"], spec)
    intro = next((c for c in COMMUNICATION if c["id"] == "comm_introduction"), None)
    if intro:
        says = (answers.get("biodata") or {}).get("introduction") or \
            "Good morning, doctor."
        if "introduction" not in biodata:
            biodata["introduction"] = {
                "id": "bio_introduction", "rubric_id": "comm_introduction",
                "cue": list(intro["cue"]), "patient_says": says}

    # 5. Weights, only where the case did not set its own.
    weights = scoring.setdefault("phase_weights", {})
    if not weights:
        scoring["phase_weights"] = dict(DEFAULT_PHASE_WEIGHTS)

    out["standard_version"] = STANDARD_VERSION
    return out


def boilerplate_ids() -> set[str]:
    """Every rubric id the proforma owns. Used by tests and by the editor to
    show an author what they do not have to write."""
    ids = {spec["rubric_id"] for spec in BIODATA.values()}
    for slots in HISTORY.values():
        ids |= {spec["rubric_id"] for spec in slots.values()}
    ids |= {spec["rubric_id"] for spec in GENERAL_EXAM.values()}
    ids |= {spec["id"] for spec in COMMUNICATION}
    return ids
