import os
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from fastapi import HTTPException

from app.api.dependencies import AuthUser
from app.api.routes import billing
from app.core.config import Settings
from app.services import flutterwave as flw
from app.services import geo
from app.services import plan_enforcement as pe


class _FakeProfilesQuery:
    def select(self, *_args, **_kwargs):
        return self

    def eq(self, *_args, **_kwargs):
        return self

    def single(self):
        return self

    async def execute(self):
        return SimpleNamespace(
            data={
                "display_name": "Test User",
                "email": "test@example.com",
            }
        )


class _FakeSupabaseClient:
    def table(self, _name: str):
        return _FakeProfilesQuery()


class BillingTests(unittest.IsolatedAsyncioTestCase):
    async def test_checkout_maps_flutterwave_auth_failure_to_bad_gateway(self):
        async def fake_acreate_client(*_args, **_kwargs):
            return _FakeSupabaseClient()

        async def fake_create_payment_link(**_kwargs):
            raise flw.FlutterwaveAPIError(
                "Billing provider authentication failed. Check FLUTTERWAVE_SECRET_KEY in backend/.env.",
                status_code=401,
            )

        with patch.object(billing, "acreate_client", fake_acreate_client):
            with patch.object(billing.flw, "create_payment_link", fake_create_payment_link):
                with self.assertRaises(HTTPException) as ctx:
                    await billing.create_checkout(
                        billing.CheckoutRequest(
                            plan="premium",
                            billing_cycle="monthly",
                            currency="NGN",
                        ),
                        AuthUser(id="user-12345678", email="test@example.com"),
                    )

        self.assertEqual(ctx.exception.status_code, 502)
        self.assertIn("Billing provider authentication failed", ctx.exception.detail)


class EffectivePlanTests(unittest.TestCase):
    """Read-time expiry collapse — must agree with the expire_lapsed_subscriptions() cron."""

    def setUp(self):
        self.now = datetime(2026, 7, 22, 12, 0, tzinfo=timezone.utc)

    def _end(self, **delta):
        return (self.now + timedelta(**delta)).isoformat()

    def test_free_plan_untouched(self):
        self.assertEqual(
            pe.effective_plan("free", "active", self._end(days=-100), now=self.now),
            ("free", "active"),
        )

    def test_active_within_period_stays_paid(self):
        self.assertEqual(
            pe.effective_plan("premium", "active", self._end(days=20), now=self.now),
            ("premium", "active"),
        )

    def test_lapsed_within_grace_stays_paid(self):
        # Ended 1 day ago — inside the 3-day grace, so still paid.
        self.assertEqual(
            pe.effective_plan("standard", "active", self._end(days=-1), now=self.now),
            ("standard", "active"),
        )

    def test_lapsed_beyond_grace_collapses_to_free(self):
        self.assertEqual(
            pe.effective_plan("premium", "active", self._end(days=-4), now=self.now),
            ("free", "expired"),
        )

    def test_cancelled_but_still_in_period_keeps_access(self):
        self.assertEqual(
            pe.effective_plan("premium", "cancelled", self._end(days=5), now=self.now),
            ("premium", "cancelled"),
        )

    def test_missing_period_end_does_not_expire(self):
        self.assertEqual(
            pe.effective_plan("premium", "active", None, now=self.now),
            ("premium", "active"),
        )

    def test_unparseable_period_end_fails_open(self):
        self.assertFalse(pe.is_period_expired("not-a-date", now=self.now))

    def test_z_suffix_timestamp_parsed(self):
        self.assertTrue(
            pe.is_period_expired("2026-07-01T00:00:00Z", now=self.now)  # >3 days before now
        )


class BillingCycleTests(unittest.TestCase):
    """
    Weekly billing (migration 095). The grace window is the whole point: three
    days is 10% of a month but 43% of a week, so a shared constant would hand a
    lapsed weekly subscriber ten days of access — and, through
    campaign_plan_source(), a free second entry into the following week's draw.
    """

    def setUp(self):
        self.now = datetime(2026, 7, 22, 12, 0, tzinfo=timezone.utc)

    def _end(self, **delta):
        return (self.now + timedelta(**delta)).isoformat()

    def test_period_length_per_cycle(self):
        self.assertEqual(pe.period_days_for("weekly"), 7)
        self.assertEqual(pe.period_days_for("monthly"), 31)
        self.assertEqual(pe.period_days_for("yearly"), 365)

    def test_unknown_cycle_falls_back_to_monthly(self):
        self.assertEqual(pe.normalize_cycle("fortnightly"), "monthly")
        self.assertEqual(pe.normalize_cycle(None), "monthly")
        self.assertEqual(pe.period_days_for(None), 31)
        self.assertEqual(pe.grace_for(None), pe.SUBSCRIPTION_GRACE)

    def test_weekly_grace_is_shorter_than_monthly(self):
        self.assertEqual(pe.grace_for("weekly"), timedelta(days=1))
        self.assertEqual(pe.grace_for("monthly"), timedelta(days=3))

    def test_weekly_lapsed_two_days_is_expired(self):
        # The same timestamp that a monthly subscriber survives.
        ended = self._end(days=-2)
        self.assertTrue(
            pe.is_period_expired(ended, now=self.now, billing_cycle="weekly")
        )
        self.assertFalse(
            pe.is_period_expired(ended, now=self.now, billing_cycle="monthly")
        )

    def test_weekly_within_grace_keeps_access(self):
        self.assertEqual(
            pe.effective_plan(
                "standard",
                "active",
                self._end(hours=-12),
                billing_cycle="weekly",
                now=self.now,
            ),
            ("standard", "active"),
        )

    def test_weekly_beyond_grace_collapses_to_free(self):
        self.assertEqual(
            pe.effective_plan(
                "premium",
                "active",
                self._end(days=-2),
                billing_cycle="weekly",
                now=self.now,
            ),
            ("free", "expired"),
        )

    def test_omitting_cycle_preserves_pre_weekly_behaviour(self):
        # Every call site that predates 095 passes no cycle and must not move.
        self.assertEqual(
            pe.effective_plan("premium", "active", self._end(days=-2), now=self.now),
            ("premium", "active"),
        )

    def test_explicit_grace_still_overrides_cycle(self):
        self.assertFalse(
            pe.is_period_expired(
                self._end(days=-2),
                now=self.now,
                billing_cycle="weekly",
                grace=timedelta(days=10),
            )
        )

    def test_weekly_is_an_accepted_cycle(self):
        self.assertIn("weekly", pe.BILLING_CYCLES)

    def test_weekly_fallback_prices_exist_for_both_plans(self):
        for plan in ("standard", "premium"):
            for currency in ("NGN", "USD"):
                self.assertGreater(
                    flw.PLAN_PRICES_WEEKLY[plan][currency]["amount"], 0
                )

    def test_weekly_is_priced_above_a_quarter_of_monthly(self):
        # Weekly buys a lower barrier to the first charge, not a cheaper year.
        # If four weeks ever undercuts a month, the monthly plan is unsellable.
        for plan in ("standard", "premium"):
            for currency in ("NGN", "USD"):
                weekly = flw.PLAN_PRICES_WEEKLY[plan][currency]["amount"]
                monthly = flw.PLAN_PRICES[plan][currency]["amount"]
                self.assertGreater(weekly * 4, monthly, f"{plan}/{currency}")


class PlayRenewalCycleTests(unittest.TestCase):
    """
    A Google Play renewal must carry the billing cycle through to profiles.

    Dropping it leaves a weekly subscriber reading 'monthly', which buys them
    campaign_grace_days('monthly') = 3 days of grace instead of 1 — long enough
    to carry a lapsed weekly subscriber into the following week's draw on a
    single charge. That is the free second entry migration 095 exists to stop.
    """

    def setUp(self):
        self.now = datetime(2026, 7, 22, 12, 0, tzinfo=timezone.utc)

    def test_weekly_renewal_writes_weekly_cycle(self):
        payload = billing._play_renewal_payload(
            {"plan": "standard", "billing_cycle": "weekly", "expires_at": None},
            self.now,
        )
        self.assertEqual(payload["billing_cycle"], "weekly")
        self.assertEqual(
            payload["current_period_end"],
            (self.now + timedelta(days=7)).isoformat(),
        )

    def test_monthly_renewal_still_runs_31_days(self):
        payload = billing._play_renewal_payload(
            {"plan": "premium", "billing_cycle": "monthly", "expires_at": None},
            self.now,
        )
        self.assertEqual(payload["billing_cycle"], "monthly")
        self.assertEqual(
            payload["current_period_end"],
            (self.now + timedelta(days=31)).isoformat(),
        )

    def test_googles_expiry_wins_over_the_fallback(self):
        google_expiry = self.now + timedelta(days=3, hours=4)
        payload = billing._play_renewal_payload(
            {
                "plan": "standard",
                "billing_cycle": "weekly",
                "expires_at": google_expiry,
            },
            self.now,
        )
        self.assertEqual(payload["current_period_end"], google_expiry.isoformat())

    def test_unknown_cycle_falls_back_to_monthly(self):
        payload = billing._play_renewal_payload(
            {"plan": "standard", "billing_cycle": "fortnightly", "expires_at": None},
            self.now,
        )
        self.assertEqual(payload["billing_cycle"], "monthly")

    def test_renewal_marks_the_subscription_active_on_play(self):
        payload = billing._play_renewal_payload(
            {"plan": "premium", "billing_cycle": "yearly", "expires_at": None},
            self.now,
        )
        self.assertEqual(payload["plan"], "premium")
        self.assertEqual(payload["plan_status"], "active")
        self.assertEqual(payload["billing_provider"], "google_play")


class SubscriptionIdCaptureTests(unittest.TestCase):
    """
    Capturing the Flutterwave subscription ID is opportunistic: the provider
    does not reliably expose it, so absence is normal and must never raise.
    """

    def test_reads_a_flat_subscription_id(self):
        self.assertEqual(
            billing._extract_subscription_id({"subscription_id": 90210}), "90210"
        )

    def test_reads_a_nested_subscription_object(self):
        self.assertEqual(
            billing._extract_subscription_id({"subscription": {"id": "abc-1"}}),
            "abc-1",
        )

    def test_absent_or_malformed_payloads_return_none(self):
        for payload in (
            {},
            {"subscription_id": None},
            {"subscription_id": ""},
            {"subscription": {}},
            {"subscription": "  "},
            None,
        ):
            self.assertIsNone(billing._extract_subscription_id(payload), payload)


class CancelSubscriptionTests(unittest.IsolatedAsyncioTestCase):
    """
    /cancel has to stop the charge at Flutterwave, not just in our database.

    Once a payment plan ID is configured, Flutterwave owns the recurrence: a
    local-only flip leaves the card being charged on a subscription the user
    has already cancelled.
    """

    async def test_only_active_subscriptions_are_cancelled(self):
        listed = [
            {"id": 1, "status": "active"},
            {"id": 2, "status": "cancelled"},
            {"id": 3, "status": "ACTIVE"},
        ]
        cancelled: list[str] = []

        async def fake_list(**_kwargs):
            return listed

        async def fake_cancel(sub_id):
            cancelled.append(str(sub_id))
            return {}

        with patch.object(flw, "list_subscriptions", fake_list), \
                patch.object(flw, "cancel_subscription", fake_cancel):
            result = await flw.cancel_subscriptions_for("a@b.com")

        # Re-cancelling an already-cancelled subscription is a 400 that would
        # abort the loop before reaching a genuinely live one.
        self.assertEqual(cancelled, ["1", "3"])
        self.assertEqual(result, ["1", "3"])

    async def test_malformed_rows_are_skipped(self):
        async def fake_list(**_kwargs):
            return ["not-a-dict", {"status": "active"}, {"id": 7, "status": "active"}]

        async def fake_cancel(_sub_id):
            return {}

        with patch.object(flw, "list_subscriptions", fake_list), \
                patch.object(flw, "cancel_subscription", fake_cancel):
            self.assertEqual(await flw.cancel_subscriptions_for("a@b.com"), ["7"])


class ReferralBonusPlanTests(unittest.TestCase):
    """
    Referral bonus days (migration 091) layered on top of the paid plan.

    The bonus is a fallback, never an override — the paid plan always wins
    while its period is valid.
    """

    def setUp(self):
        self.now = datetime(2026, 7, 22, 12, 0, tzinfo=timezone.utc)

    def _at(self, **delta):
        return (self.now + timedelta(**delta)).isoformat()

    def test_free_user_with_live_bonus_gets_premium(self):
        self.assertEqual(
            pe.effective_plan(
                "free", "active", None,
                bonus_pro_until=self._at(days=5), now=self.now,
            ),
            ("premium", "active"),
        )

    def test_free_user_with_spent_bonus_stays_free(self):
        self.assertEqual(
            pe.effective_plan(
                "free", "active", None,
                bonus_pro_until=self._at(days=-1), now=self.now,
            ),
            ("free", "active"),
        )

    def test_lapsed_paid_user_falls_back_to_bonus(self):
        # Paid period ended beyond the grace window, but referral days remain.
        self.assertEqual(
            pe.effective_plan(
                "premium", "active", self._at(days=-4),
                bonus_pro_until=self._at(days=3), now=self.now,
            ),
            ("premium", "active"),
        )

    def test_live_paid_plan_wins_over_bonus(self):
        # A standard subscriber with bonus days must NOT be silently moved onto
        # premium — grant_bonus_pro_days() stacks their days after the paid
        # period instead, so nothing is lost by ignoring the bonus here.
        self.assertEqual(
            pe.effective_plan(
                "standard", "active", self._at(days=10),
                bonus_pro_until=self._at(days=30), now=self.now,
            ),
            ("standard", "active"),
        )

    def test_bonus_absent_matches_legacy_behaviour(self):
        # No bonus argument at all — the pre-091 call signature must be unchanged.
        self.assertEqual(
            pe.effective_plan("premium", "active", self._at(days=-4), now=self.now),
            ("free", "expired"),
        )

    def test_unparseable_bonus_fails_closed(self):
        # Opposite of is_period_expired's fail-open: a bad value must not hand
        # out paid access nobody paid for.
        self.assertFalse(pe.is_bonus_active("not-a-date", now=self.now))

    def test_naive_and_z_suffix_timestamps_parsed(self):
        self.assertTrue(pe.is_bonus_active("2026-07-25T00:00:00Z", now=self.now))
        self.assertTrue(pe.is_bonus_active("2026-07-25T00:00:00", now=self.now))
        self.assertFalse(pe.is_bonus_active(None, now=self.now))


class _FakePlanQuery:
    def __init__(self, row):
        self._row = row

    def select(self, *_args, **_kwargs):
        return self

    def eq(self, *_args, **_kwargs):
        return self

    def single(self):
        return self

    async def execute(self):
        return SimpleNamespace(data=self._row)


class _FakePlanClient:
    def __init__(self, row):
        self._row = row

    def table(self, _name):
        return _FakePlanQuery(self._row)


class ResolvePlanAmountTests(unittest.IsolatedAsyncioTestCase):
    """Charge amount must come from subscription_plans, so admin edits take effect."""

    async def test_reads_db_price(self):
        sb = _FakePlanClient({"monthly_price_ngn": 4200})
        amt, cur = await billing.resolve_plan_amount(sb, "standard", "monthly", "NGN")
        self.assertEqual(amt, 4200.0)
        self.assertEqual(cur, "NGN")

    async def test_unsupported_currency_falls_back_to_usd(self):
        sb = _FakePlanClient({"monthly_price_usd": 14.99})
        amt, cur = await billing.resolve_plan_amount(sb, "premium", "monthly", "GBP")
        self.assertEqual(amt, 14.99)
        self.assertEqual(cur, "USD")

    async def test_missing_price_returns_none_for_fallback(self):
        sb = _FakePlanClient({"monthly_price_ngn": None})
        amt, cur = await billing.resolve_plan_amount(sb, "standard", "monthly", "NGN")
        self.assertIsNone(amt)
        self.assertEqual(cur, "NGN")

    async def test_zero_price_returns_none_for_fallback(self):
        sb = _FakePlanClient({"yearly_price_usd": 0})
        amt, _cur = await billing.resolve_plan_amount(sb, "premium", "yearly", "USD")
        self.assertIsNone(amt)


class GeoHelpersTests(unittest.TestCase):
    """Pure helpers behind IP-based currency selection."""

    def test_forwarded_for_picks_first_public_client(self):
        self.assertEqual(
            geo.client_ip_from_headers("102.90.81.53, 10.0.0.1"), "102.90.81.53"
        )

    def test_skips_private_hops_for_first_public_ip(self):
        self.assertEqual(
            geo.client_ip_from_headers("10.0.0.5, 102.90.81.53"), "102.90.81.53"
        )

    def test_strips_port_and_rejects_loopback(self):
        self.assertEqual(geo.client_ip_from_headers("1.2.3.4:5678"), "1.2.3.4")
        self.assertIsNone(geo.client_ip_from_headers("127.0.0.1"))
        self.assertIsNone(geo.client_ip_from_headers(None, None))

    def test_currency_for_country(self):
        self.assertEqual(geo.currency_for_country("NG"), "NGN")
        self.assertEqual(geo.currency_for_country("ng"), "NGN")
        self.assertEqual(geo.currency_for_country("US"), "USD")
        self.assertEqual(geo.currency_for_country(None), "USD")


class _FakeUpdateQuery:
    def __init__(self, sink):
        self._sink = sink

    def update(self, payload):
        self._sink["update"] = payload
        return self

    def eq(self, *_args, **_kwargs):
        return self

    async def execute(self):
        self._sink["executed"] = True
        return SimpleNamespace(data=None)


class _FakeUpdateClient:
    def __init__(self):
        self.sink: dict = {}

    def table(self, _name):
        return _FakeUpdateQuery(self.sink)


class _FakeRequest:
    def __init__(self, headers):
        self.headers = headers


class ResolveCurrencyTests(unittest.IsolatedAsyncioTestCase):
    """Server-side currency: geo-locate free users, never touch paid users."""

    def _req(self, xff="102.90.81.53"):
        return _FakeRequest({"x-forwarded-for": xff} if xff else {})

    async def test_paid_user_keeps_stored_currency_without_geo(self):
        sb = _FakeUpdateClient()
        with patch.object(billing.geo, "country_from_ip") as geo_mock:
            cur, cc = await billing._resolve_currency(
                self._req(), sb, "u1", "premium",
                {"billing_currency": "USD", "country_code": "US"},
            )
        self.assertEqual((cur, cc), ("USD", "US"))
        geo_mock.assert_not_called()
        self.assertNotIn("update", sb.sink)

    async def test_free_user_nigeria_ip_resolves_ngn(self):
        sb = _FakeUpdateClient()

        async def fake_country(_ip, **_kw):
            return "NG"

        with patch.object(billing.geo, "country_from_ip", fake_country):
            cur, cc = await billing._resolve_currency(
                self._req(), sb, "u2", "free",
                {"billing_currency": "NGN", "country_code": "NG"},
            )
        self.assertEqual((cur, cc), ("NGN", "NG"))
        # Already consistent — no needless self-heal write.
        self.assertNotIn("update", sb.sink)

    async def test_free_user_us_ip_flips_to_usd_and_self_heals(self):
        sb = _FakeUpdateClient()

        async def fake_country(_ip, **_kw):
            return "US"

        with patch.object(billing.geo, "country_from_ip", fake_country):
            cur, cc = await billing._resolve_currency(
                self._req(), sb, "u3", "free",
                {"billing_currency": "NGN", "country_code": "NG"},
            )
        self.assertEqual((cur, cc), ("USD", "US"))
        self.assertEqual(sb.sink["update"], {"country_code": "US", "billing_currency": "USD"})

    async def test_poisoned_ngn_user_healed_back_to_ngn(self):
        sb = _FakeUpdateClient()

        async def fake_country(_ip, **_kw):
            return "NG"

        with patch.object(billing.geo, "country_from_ip", fake_country):
            cur, _cc = await billing._resolve_currency(
                self._req(), sb, "u4", "free",
                {"billing_currency": "USD", "country_code": "NG"},  # old browser-locale poison
            )
        self.assertEqual(cur, "NGN")
        self.assertEqual(sb.sink["update"]["billing_currency"], "NGN")

    async def test_no_client_ip_keeps_stored_and_skips_geo(self):
        sb = _FakeUpdateClient()
        with patch.object(billing.geo, "country_from_ip") as geo_mock:
            cur, cc = await billing._resolve_currency(
                self._req(xff=None), sb, "u5", "free",
                {"billing_currency": "NGN", "country_code": "NG"},
            )
        self.assertEqual((cur, cc), ("NGN", "NG"))
        geo_mock.assert_not_called()

    async def test_geo_unavailable_keeps_stored(self):
        sb = _FakeUpdateClient()

        async def fake_country(_ip, **_kw):
            return None  # lookup failed / rate-limited

        with patch.object(billing.geo, "country_from_ip", fake_country):
            cur, cc = await billing._resolve_currency(
                self._req(), sb, "u6", "free",
                {"billing_currency": "USD", "country_code": "NG"},
            )
        self.assertEqual((cur, cc), ("USD", "NG"))
        self.assertNotIn("update", sb.sink)


class SettingsTests(unittest.TestCase):
    def test_settings_load_from_backend_env_even_outside_backend_cwd(self):
        repo_root = Path(__file__).resolve().parents[2]
        backend_dir = repo_root / "backend"

        # Both files are absolute paths under backend/, so the process's cwd
        # cannot change which config it reads. `.env.local` overrides `.env`,
        # so order matters as much as membership.
        configured = [
            Path(p).resolve() for p in Settings.model_config["env_file"]
        ]
        self.assertEqual(
            configured,
            [(backend_dir / ".env").resolve(),
             (backend_dir / ".env.local").resolve()],
            msg="local overrides must come last, or .env would win over them",
        )

        original_cwd = Path.cwd()
        try:
            os.chdir(repo_root)
            fresh_settings = Settings()
        finally:
            os.chdir(original_cwd)

        self.assertEqual(fresh_settings.app_env, "development")
        self.assertEqual(fresh_settings.allowed_origins, "*")
        self.assertEqual(fresh_settings.allowed_origins_list, ["*"])

    def test_settings_normalize_legacy_embedding_model_names(self):
        legacy_settings = Settings(embedding_model="text-embedding-004")
        prefixed_legacy_settings = Settings(embedding_model="models/text-embedding-004")
        prefixed_supported_settings = Settings(embedding_model="models/gemini-embedding-001")

        self.assertEqual(legacy_settings.embedding_model, "gemini-embedding-001")
        self.assertEqual(prefixed_legacy_settings.embedding_model, "gemini-embedding-001")
        self.assertEqual(prefixed_supported_settings.embedding_model, "gemini-embedding-001")


if __name__ == "__main__":
    unittest.main()
