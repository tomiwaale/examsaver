"""
Deterministic cue matching for spoken utterances.

The session is voice, so this is where a mis-transcription either costs a mark
or does not. The tests split along the asymmetry the module is built around:
RECALL tests protect students who asked and were misheard; PRECISION tests
protect students from being credited for questions they never asked. When the
two conflict, precision wins — a student who is not credited can ask again, and
one who is wrongly credited never finds out.
"""
import json
import os
import unittest

from app.services.case_engine import matcher as M

SEED_PATH = os.path.join(
    os.path.dirname(__file__), "..", "..", "supabase", "seed", "clinical_cases",
    "acute_appendicitis_01.json",
)


def load_seed() -> dict:
    with open(SEED_PATH, encoding="utf-8") as fh:
        return json.load(fh)


class AsrKeyTest(unittest.TestCase):
    def test_spelled_abbreviations_collapse(self):
        # Deepgram returns either form depending on its mood, and students say
        # both. They have to meet.
        self.assertEqual(M.asr_key("f b c"), M.asr_key("FBC"))
        self.assertEqual(M.asr_key("d r e"), M.asr_key("DRE"))
        self.assertEqual(M.asr_key("m p"), M.asr_key("MP"))

    def test_punctuation_and_case_are_stripped(self):
        self.assertEqual("how old are you", M.asr_key("  How OLD, are   you?! "))

    def test_a_real_word_is_not_mangled_by_the_collapse(self):
        self.assertEqual("a full blood count", M.asr_key("a full blood count"))

    def test_empty_input_is_safe(self):
        for value in ("", "   ", None, 7):
            self.assertEqual("", M.asr_key(value))


class TierTest(unittest.TestCase):
    def setUp(self):
        self.m = M.compile_matcher(load_seed())

    def top(self, utterance):
        hits = self.m.match(utterance)
        return hits[0] if hits else None

    def test_exact(self):
        hit = self.top("how old are you")
        self.assertEqual(("bio_age", "exact", M.CONF_EXACT),
                         (hit.content_id, hit.tier, hit.confidence))

    def test_contains_survives_filler_and_politeness(self):
        # How a question is actually spoken.
        hit = self.top("so um did the pain move at all")
        self.assertEqual("hpc_shift", hit.content_id)
        self.assertEqual("contains", hit.tier)

    def test_ordered_when_tokens_are_separated(self):
        hit = self.top("can I please check the scrotum now")
        self.assertEqual("ex_scrotum", hit.content_id)

    def test_fuzzy_recovers_a_mis_transcribed_eponym(self):
        # "Rovsing's" is exactly the kind of word a model trained on American
        # English mangles, and it gates a scored item.
        hit = self.top("check the rovsink sign")
        self.assertEqual("ex_rovsing", hit.content_id)

    def test_fuzzy_confidence_clears_the_scorer_threshold(self):
        # 0.66 sits just above scoring.MIN_CONFIDENCE (0.60) on purpose: an
        # ASR-damaged match must still earn the mark.
        self.assertGreater(M.CONF_FUZZY, 0.60)


class RecallTest(unittest.TestCase):
    """Students who asked and should be credited."""

    def setUp(self):
        self.m = M.compile_matcher(load_seed())

    def assertElicits(self, utterance, content_id):
        hits = self.m.match(utterance)
        got = hits[0].content_id if hits else None
        self.assertEqual(content_id, got, msg=f"{utterance!r} -> {got}")

    def test_spoken_investigation_requests(self):
        for utterance, expected in [
            ("can I have a full blood count", "inv_fbc"),
            ("FBC please", "inv_fbc"),
            ("I want to do an f b c", "inv_fbc"),
            ("group and save", "inv_gxm"),
            ("would you do a widal test", "inv_widal"),
            ("let us get an abdominal ultrasound", "inv_uss"),
        ]:
            self.assertElicits(utterance, expected)

    def test_spoken_examination_requests(self):
        for utterance, expected in [
            ("let me check for pallor", "ex_pallor"),
            ("can I examine the scrotum please", "ex_scrotum"),
            ("I would like to check the testes", "ex_scrotum"),
            ("d r e", "ex_dre"),
            ("I will auscultate the abdomen", "ex_auscultation"),
        ]:
            self.assertElicits(utterance, expected)

    def test_nigerian_specific_probes(self):
        self.assertElicits("any herbal medicine or agbo", "hpc_herbal")
        self.assertElicits("who is paying for your treatment", "sh_payer")

    def test_the_critical_manoeuvre_is_reachable_several_ways(self):
        # Missing this caps the outcome, so a student who asked in any
        # reasonable way must be heard.
        for utterance in ("examine the scrotum", "check the testes",
                          "testicular examination", "can I examine the testicles"):
            self.assertElicits(utterance, "ex_scrotum")


class PrecisionTest(unittest.TestCase):
    """Students who must NOT be credited."""

    def setUp(self):
        self.m = M.compile_matcher(load_seed())

    def test_pleasantries_match_nothing(self):
        for utterance in ("good morning sir how are you feeling today",
                          "thank you very much", "okay I see",
                          "can you tell me more about that",
                          "sorry could you repeat that"):
            self.assertEqual([], self.m.match(utterance), msg=utterance)

    def test_a_short_token_is_never_fuzzy_matched(self):
        # "onset" must not fire on "unset" or "on set".
        self.assertFalse(M._within("onset", "unset", M._budget("onset")))
        self.assertEqual(0, M._budget("sign"))

    def test_containment_respects_token_boundaries(self):
        # Without this "any" matches "company" and short cues fire constantly.
        self.assertFalse(M._contains_phrase("the company policy", "any"))
        self.assertTrue(M._contains_phrase("is there any pain", "any"))

    def test_a_partial_phrase_is_not_evidence_the_phrase_was_spoken(self):
        self.assertIsNone(M._fuzzy_cover(("rovsing", "sign"), ("rovsing",)))

    def test_too_many_approximate_tokens_is_rejected(self):
        # One damaged token in three is transcription noise; three in three is
        # a different sentence.
        hits = self.m.match("chek teh scrotom")
        self.assertEqual([], hits)

    def test_an_empty_or_junk_utterance_matches_nothing(self):
        for utterance in ("", "   ", "...", "mm hmm"):
            self.assertEqual([], self.m.match(utterance))


class RankingTest(unittest.TestCase):
    def setUp(self):
        self.m = M.compile_matcher(load_seed())

    def test_results_are_capped(self):
        long_turn = ("so tell me about the pain and the vomiting and the fever "
                     "and your appetite and your bowels and your urine")
        self.assertLessEqual(len(self.m.match(long_turn)), M.DEFAULT_LIMIT)
        self.assertLessEqual(len(self.m.match(long_turn, limit=1)), 1)

    def test_one_content_id_appears_once_at_its_best_tier(self):
        hits = self.m.match("can I examine the scrotum and check the testes")
        ids = [h.content_id for h in hits]
        self.assertEqual(len(ids), len(set(ids)))

    def test_higher_confidence_ranks_first(self):
        hits = self.m.match("how old are you and did the pain move")
        self.assertTrue(all(
            hits[i].confidence >= hits[i + 1].confidence for i in range(len(hits) - 1)))

    def test_matching_is_deterministic(self):
        utterance = "can I have a full blood count and a urinalysis"
        first = [h.as_dict() for h in self.m.match(utterance)]
        for _ in range(5):
            self.assertEqual(first, [h.as_dict() for h in self.m.match(utterance)])


class PhaseScopeTest(unittest.TestCase):
    def setUp(self):
        self.m = M.compile_matcher(load_seed())

    def test_scoping_excludes_other_phases(self):
        self.assertEqual([], self.m.match("let me check for pallor", phases=["hpc"]))

    def test_scoping_keeps_the_right_phase(self):
        hits = self.m.match("let me check for pallor", phases=["examination"])
        self.assertEqual("ex_pallor", hits[0].content_id)

    def test_unscoped_matching_still_works(self):
        # A student may legitimately return to the history while examining.
        self.assertTrue(self.m.match("let me check for pallor"))

    def test_matches_carry_their_phase(self):
        hits = self.m.match("how old are you")
        self.assertEqual("biodata", hits[0].phase)


class CompileTest(unittest.TestCase):
    def test_every_cue_in_the_case_compiles(self):
        case = load_seed()
        m = M.compile_matcher(case)
        declared = sum(len(e.get("cue") or []) for _p, e in
                       __import__("app.services.case_engine.blueprint",
                                  fromlist=["x"]).iter_content(case))
        # Deduplicated per (content_id, key), so compiled <= declared.
        self.assertLessEqual(len(m.cues), declared)
        self.assertGreater(len(m.cues), 300)

    def test_cues_are_ordered_most_specific_first(self):
        m = M.compile_matcher(load_seed())
        lengths = [len(c.key) for c in m.cues]
        self.assertEqual(lengths, sorted(lengths, reverse=True))

    def test_a_malformed_blueprint_compiles_to_an_empty_matcher(self):
        for bad in ({}, {"history": None}, {"investigations": "nope"}):
            self.assertEqual([], M.compile_matcher(bad).match("anything"))


if __name__ == "__main__":
    unittest.main()


class AbbreviationTest(unittest.TestCase):
    """Spelled-out abbreviations, which is how students actually say them."""

    def setUp(self):
        self.m = M.compile_matcher(load_seed())

    def test_an_article_is_not_absorbed_into_the_abbreviation(self):
        # "a c t scan" collapsing to "act scan" meant the CT penalty never
        # fired, and a student ordering an unnecessary scan was silently not
        # marked down. Nothing raised; the penalty list was simply empty.
        self.assertEqual("a ct scan", M.asr_key("a c t scan"))
        self.assertEqual("can i have a fbc", M.asr_key("can I have a f b c"))

    def test_the_ct_request_still_triggers_its_penalty(self):
        hits = self.m.match("I would like a c t scan of the abdomen")
        self.assertEqual("inv_ct", hits[0].content_id)

    def test_abbreviations_match_spoken_either_way(self):
        for utterance in ("f b c", "FBC", "can I have an f b c"):
            hits = self.m.match(utterance)
            self.assertEqual("inv_fbc", hits[0].content_id, msg=utterance)

    def test_a_real_phrase_is_untouched(self):
        self.assertEqual("a full blood count", M.asr_key("a full blood count"))


class EndToEndTest(unittest.TestCase):
    """A whole spoken clerking, matched and scored.

    Unit tests did not catch either of the two bugs this test was written after
    — a swallowed article that killed the CT penalty, and a missing allergy cue.
    Both were silent: no exception, just a mark that never moved.
    """

    HISTORY = [
        "how old are you", "what is your occupation", "what tribe are you from",
        "what brought you to the hospital today", "how long has this been going on",
        "where exactly is the pain", "did the pain move at all", "how did it start",
        "how is your appetite", "have you been vomiting", "any fever",
        "did you take anything before coming", "any herbal medicine or agbo",
        "are you allergic to any drug", "who is paying for your treatment",
    ]

    def setUp(self):
        self.case = load_seed()
        self.m = M.compile_matcher(self.case)

    def matched_ids(self, turns):
        out = set()
        for turn in turns:
            for hit in self.m.match(turn):
                out.add(hit.content_id)
        return out

    def test_a_competent_history_is_almost_entirely_matched_by_cues(self):
        # The classifier is the fallback, not the default. If cues stop carrying
        # most of the traffic the cost model stops holding.
        unmatched = [t for t in self.HISTORY if not self.m.match(t)]
        self.assertEqual([], unmatched)

    def test_allergy_is_elicited_the_way_it_is_actually_asked(self):
        self.assertIn("dh_allergy", self.matched_ids(["are you allergic to any drug"]))

    def test_no_turn_matches_more_than_the_cap(self):
        for turn in self.HISTORY:
            self.assertLessEqual(len(self.m.match(turn)), M.DEFAULT_LIMIT)

    def test_greetings_inside_a_clerking_still_match_nothing(self):
        self.assertEqual([], self.m.match("good morning sir my name is doctor bola"))
