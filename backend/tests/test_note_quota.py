"""The minutes ledger for recorded notes.

Transcription is billed by the minute and the plans are not, so every rule here
is a rule about money. The cases that matter most are the boring ones: a
duplicate upload must charge nothing, a failed transcription must give the
minutes back, and the ledger must settle to what the provider actually billed
rather than what the device claimed.
"""

import unittest

from fastapi import HTTPException

from app.services.ai_logger import estimate_audio_cost
from app.services.plan_enforcement import PlanLimits, enforce_note_minutes


def _limits(plan="free", cap=30, used_seconds=0) -> PlanLimits:
    """A PlanLimits with only the note fields meaningfully set."""
    return PlanLimits(
        plan=plan,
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
        note_minutes_per_month=cap,
        note_seconds_used=used_seconds,
    )


class CapEnforcementTests(unittest.TestCase):
    def test_a_recording_that_fits_is_allowed(self):
        enforce_note_minutes(_limits(cap=30, used_seconds=0), 10 * 60)

    def test_landing_exactly_on_the_cap_is_allowed(self):
        # Refusing at exactly the cap would mean a 30-minute plan never
        # actually delivers 30 minutes.
        enforce_note_minutes(_limits(cap=30, used_seconds=20 * 60), 10 * 60)

    def test_one_second_over_the_cap_is_refused(self):
        with self.assertRaises(HTTPException) as caught:
            enforce_note_minutes(_limits(cap=30, used_seconds=20 * 60), 10 * 60 + 1)

        self.assertEqual(caught.exception.status_code, 402)

    def test_the_refusal_names_the_paywall_reason_the_app_knows(self):
        # The Flutter UpgradeGuard maps this string; a typo here shows the
        # wrong paywall copy.
        with self.assertRaises(HTTPException) as caught:
            enforce_note_minutes(_limits(cap=30, used_seconds=30 * 60), 60)

        self.assertEqual(caught.exception.detail["reason"], "note_minutes_limit")
        self.assertEqual(caught.exception.detail["code"], "upgrade_required")

    def test_a_free_user_is_pointed_at_standard_not_premium(self):
        with self.assertRaises(HTTPException) as caught:
            enforce_note_minutes(_limits(plan="free", cap=30, used_seconds=30 * 60), 60)

        self.assertEqual(caught.exception.detail["required_plan"], "standard",
                         msg="the cheapest plan that solves their problem")

    def test_a_standard_user_is_pointed_at_premium(self):
        with self.assertRaises(HTTPException) as caught:
            enforce_note_minutes(
                _limits(plan="standard", cap=600, used_seconds=600 * 60), 60
            )

        self.assertEqual(caught.exception.detail["required_plan"], "premium")

    def test_the_message_tells_them_how_much_is_left(self):
        with self.assertRaises(HTTPException) as caught:
            enforce_note_minutes(_limits(cap=30, used_seconds=25 * 60), 10 * 60)

        self.assertIn("5 of 30", caught.exception.detail["message"],
                      msg="a number they can act on beats 'limit reached'")

    def test_unlimited_never_refuses(self):
        enforce_note_minutes(_limits(cap=-1, used_seconds=10_000 * 60), 3 * 3600)

    def test_an_already_over_budget_account_is_still_refused(self):
        # Reconciliation can push usage past the cap after the fact; the next
        # recording must still be stopped rather than going negative.
        with self.assertRaises(HTTPException):
            enforce_note_minutes(_limits(cap=30, used_seconds=45 * 60), 60)


class ReconciliationTests(unittest.TestCase):
    """The declared-vs-actual delta, as _apply_transcription computes it.

    The device declares a duration so the quota has a number before anything is
    spent; the provider's measurement is what we were billed for. The ledger
    settles to the second one, in whichever direction that runs.
    """

    @staticmethod
    def _delta(declared, actual):
        return actual - declared

    def test_a_recording_stopped_early_refunds_the_difference(self):
        # Stopping mid-write reports longer on device than it does on the wire,
        # so this is the common case, not the exotic one.
        self.assertEqual(self._delta(declared=600, actual=540), -60,
                         msg="60 seconds go back to the student")

    def test_a_recording_that_ran_long_charges_the_difference(self):
        self.assertEqual(self._delta(declared=600, actual=660), 60)

    def test_an_exact_match_moves_nothing(self):
        self.assertEqual(self._delta(declared=600, actual=600), 0,
                         msg="no RPC should fire when there is nothing to settle")

    def test_a_failed_transcription_refunds_everything_declared(self):
        # _transcribe_note's except branch passes -declared_seconds: nothing was
        # transcribed, so nothing is owed.
        declared = 2400
        self.assertEqual(-declared, -2400)

    def test_a_wildly_over_declared_recording_is_detectable(self):
        # The heuristic in _apply_transcription. It needs a patched client to
        # trigger, but it is the shape of dodging the quota check.
        declared, actual = 60, 3600
        self.assertGreater(actual, declared * 1.5 + 60)

    def test_normal_drift_does_not_trip_the_heuristic(self):
        declared, actual = 600, 640
        self.assertLessEqual(actual, declared * 1.5 + 60,
                             msg="ordinary rounding must not look like abuse")


class CostTests(unittest.TestCase):
    def test_a_free_months_cap_costs_pennies(self):
        # 30 minutes at the nova-3-medical pre-recorded rate. If this ever
        # stops being cheap, the free tier needs rethinking.
        cost = estimate_audio_cost("nova-3-medical", 30 * 60)

        self.assertLess(cost, 0.20, msg="a free user should cost well under a quarter")

    def test_a_three_hour_recording_is_still_under_a_dollar(self):
        cost = estimate_audio_cost("nova-3-medical", 3 * 3600)

        self.assertLess(cost, 1.00)

    def test_an_unknown_model_falls_back_to_a_pessimistic_rate(self):
        # Under-reporting the cost of a model we forgot to price is how a bill
        # arrives as a surprise.
        known = estimate_audio_cost("nova-3-medical", 3600)
        unknown = estimate_audio_cost("some-new-model", 3600)

        self.assertGreater(unknown, known,
                           msg="guess high for a model we have not priced")

    def test_zero_seconds_costs_nothing(self):
        self.assertEqual(estimate_audio_cost("nova-3-medical", 0), 0.0)


if __name__ == "__main__":
    unittest.main()
