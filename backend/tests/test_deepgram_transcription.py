"""Parsing a Deepgram response into something a student would want to read.

Most of what gets recorded has more than one voice in it — a lecturer taking
questions, a consultant quizzing students round a bed. If the speakers run
together, the transcript is a wall of text nobody studies from; if the duration
is wrong, we bill the wrong number of minutes; if an empty response slips
through, we save a blank note and charge for it. These pin all three.

No network: everything here runs against saved response shapes.
"""

import unittest

from app.services.ai_generator.generator import GenerationUnavailableError
from app.services.transcription import deepgram


def _response(*, utterances=None, paragraphs=None, flat="", duration=125.5):
    """One Deepgram response body, with only the parts under test filled in."""
    alternative = {"transcript": flat}
    if paragraphs is not None:
        alternative["paragraphs"] = {"transcript": paragraphs}

    body = {
        "metadata": {"duration": duration, "request_id": "req-abc-123"},
        "results": {"channels": [{"alternatives": [alternative]}]},
    }
    if utterances is not None:
        body["results"]["utterances"] = utterances
    return body


class TranscriptShapeTests(unittest.TestCase):
    def test_two_speakers_become_labelled_blocks(self):
        result = deepgram.parse_response(_response(utterances=[
            {"speaker": 0, "transcript": "What are the differentials here?"},
            {"speaker": 1, "transcript": "Cholecystitis, or a perforated ulcer."},
        ]))

        self.assertIn("**Speaker 1:** What are the differentials here?", result.transcript,
                      msg="the consultant's question should be attributed")
        self.assertIn("**Speaker 2:** Cholecystitis, or a perforated ulcer.", result.transcript,
                      msg="the student's answer should be a separate block")
        self.assertEqual(result.speaker_count, 2)

    def test_consecutive_utterances_from_one_speaker_are_merged(self):
        # Deepgram emits an utterance per pause, so without merging a transcript
        # is one short line per breath — correct, and miserable to read back.
        result = deepgram.parse_response(_response(utterances=[
            {"speaker": 0, "transcript": "Day three post-op."},
            {"speaker": 0, "transcript": "Afebrile, obs stable."},
            {"speaker": 1, "transcript": "Any wound concerns?"},
        ]))

        self.assertIn("**Speaker 1:** Day three post-op. Afebrile, obs stable.",
                      result.transcript,
                      msg="one speaker's consecutive lines belong in one block")
        self.assertEqual(
            result.transcript.count("**Speaker 1:**"), 1,
            msg="the same speaker should not be re-labelled mid-block")

    def test_a_single_speaker_falls_back_to_paragraphs(self):
        # Diarisation on a solo dictation returns one speaker; labelling it
        # "Speaker 1:" would be noise, so the paragraph text is better.
        result = deepgram.parse_response(_response(
            utterances=[{"speaker": 0, "transcript": "The patient is comfortable."}],
            paragraphs="The patient is comfortable.\n\nNo further concerns.",
        ))

        self.assertNotIn("Speaker", result.transcript,
                         msg="a one-speaker recording needs no speaker labels")
        self.assertIn("No further concerns.", result.transcript,
                      msg="paragraph breaks should survive")

    def test_a_single_speakers_own_label_is_stripped(self):
        # With diarize on, Deepgram writes its own "Speaker 0:" into the
        # paragraph text. This path only runs for one speaker, where a label is
        # noise — and the one it writes is zero-indexed, so it reached the
        # student as "Speaker 0".
        result = deepgram.parse_response(_response(
            paragraphs="Speaker 0: The commonest cause is gallstones.\n\n"
                       "Speaker 0: Start co-amoxiclav 625 mg.",
        ))

        self.assertNotIn("Speaker 0", result.transcript)
        self.assertNotIn("Speaker", result.transcript)
        self.assertIn("625 mg", result.transcript,
                      msg="stripping the label must not touch the content")

    def test_no_paragraphs_falls_back_to_the_flat_transcript(self):
        result = deepgram.parse_response(_response(flat="Lecture notes."))

        self.assertEqual(result.transcript, "Lecture notes.",
                         msg="the raw run is the last resort, not an error")


class DurationTests(unittest.TestCase):
    def test_provider_duration_is_what_lands_in_the_result(self):
        # This is the number the ledger settles to — the device's claim only
        # ever gates the quota check before anything is spent.
        result = deepgram.parse_response(_response(flat="x", duration=2718.25))

        self.assertAlmostEqual(result.duration_seconds, 2718.25, places=2,
                               msg="we bill on the provider's measurement")

    def test_the_request_id_is_kept_for_support(self):
        result = deepgram.parse_response(_response(flat="x"))

        self.assertEqual(result.request_id, "req-abc-123",
                         msg="one bad transcript should be traceable without guessing")


class EmptyAndBrokenTests(unittest.TestCase):
    def test_an_empty_transcript_raises_rather_than_saving_a_blank_note(self):
        with self.assertRaises(ValueError):
            deepgram.parse_response(_response(flat="   "))

    def test_whitespace_only_utterances_do_not_count_as_a_transcript(self):
        with self.assertRaises(ValueError):
            deepgram.parse_response(_response(utterances=[
                {"speaker": 0, "transcript": "  "},
                {"speaker": 1, "transcript": ""},
            ]))


class _FakeResponse:
    def __init__(self, status_code, headers=None, text=""):
        self.status_code = status_code
        self.headers = headers or {}
        self.text = text


class ErrorMappingTests(unittest.TestCase):
    """Retryable vs. hopeless is the distinction that decides whether a
    student's minutes come back and whether their recording is kept."""

    def test_429_is_retryable_and_carries_the_servers_retry_after(self):
        with self.assertRaises(GenerationUnavailableError) as caught:
            deepgram._raise_for_status(
                _FakeResponse(429, headers={"Retry-After": "90"})
            )

        self.assertEqual(caught.exception.retry_after, 90,
                         msg="backing off for as long as the server asked for")

    def test_503_is_retryable_with_a_sane_default_backoff(self):
        with self.assertRaises(GenerationUnavailableError) as caught:
            deepgram._raise_for_status(_FakeResponse(503))

        self.assertGreater(caught.exception.retry_after, 0)

    def test_a_bad_key_reads_as_retryable_to_the_student(self):
        # Our misconfiguration is not their fault, and there is nothing useful
        # they could do with the real reason.
        with self.assertRaises(GenerationUnavailableError):
            deepgram._raise_for_status(_FakeResponse(401, text="invalid credentials"))

    def test_corrupt_audio_is_permanent_so_the_minutes_are_refunded(self):
        # ValueError is what puts the note into `error` and gives the minutes
        # back; a GenerationUnavailableError here would retry forever.
        with self.assertRaises(ValueError):
            deepgram._raise_for_status(_FakeResponse(400, text="failed to process audio"))

    def test_too_large_is_permanent_too(self):
        with self.assertRaises(ValueError):
            deepgram._raise_for_status(_FakeResponse(413))

    def test_a_success_raises_nothing(self):
        deepgram._raise_for_status(_FakeResponse(200))


class RequestParamTests(unittest.TestCase):
    def test_doses_are_never_redacted(self):
        # The regression this exists for: `redact=numbers` was on originally,
        # and it strips EVERY numeric token — a live transcript came back with
        # "co-amoxiclav 625 mg" as "co-amoxiclav * mg". For a medical student
        # the dose is the fact, and questions generated from a transcript with
        # the doses deleted look authoritative and are useless.
        params = dict_of_pairs(deepgram._params(None))

        self.assertNotIn("numbers", params.get("redact", []),
                         msg="numeric redaction eats drug doses and lab values")

    def test_card_shaped_redaction_stays_on(self):
        # Cheap and cannot match a dose, so it costs nothing to keep.
        params = dict_of_pairs(deepgram._params(None))

        self.assertIn("pci", params["redact"])

    def test_diarisation_is_requested(self):
        params = dict_of_pairs(deepgram._params(None))

        self.assertEqual(params["diarize"], ["true"],
                         msg="speaker separation is what makes a round readable")

    def test_a_callback_url_switches_on_async_delivery(self):
        params = dict_of_pairs(deepgram._params("https://example.test/cb"))

        self.assertEqual(params["callback"], ["https://example.test/cb"])
        self.assertEqual(params["callback_method"], ["post"])

    def test_no_callback_url_means_no_callback_params(self):
        params = dict_of_pairs(deepgram._params(None))

        self.assertNotIn("callback", params)


def dict_of_pairs(pairs):
    """Collect repeated query params, which `redact` relies on."""
    out = {}
    for key, value in pairs:
        out.setdefault(key, []).append(value)
    return out


if __name__ == "__main__":
    unittest.main()
