"""
Plan enforcement service.

Fetches the user's current plan limits and usage, then raises
HTTP 402 / 403 errors with structured payloads that the Flutter
app reads to show the correct paywall trigger.

All limit definitions live in the subscription_plans DB table —
never hardcoded here — so you can update limits without a deploy.
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Literal, Optional

from fastapi import HTTPException, status
from supabase import AClient

# ─────────────────────────────────────────────
# Billing cycles, periods and grace
# ─────────────────────────────────────────────

# The cycles checkout accepts. 'weekly' exists for the acquisition campaign:
# a week of access is a far smaller ask than a month, and the campaign draws
# weekly, so the ticket and the prize share a cadence.
BILLING_CYCLES: tuple[str, ...] = ("weekly", "monthly", "yearly")

DEFAULT_BILLING_CYCLE = "monthly"

# How long one paid period runs. Monthly is 31 days rather than 30 —
# deliberately generous, and preserved from the original hardcoding.
CYCLE_PERIOD_DAYS: dict[str, int] = {"weekly": 7, "monthly": 31, "yearly": 365}

# Grace after a period ends before paid access is revoked. It exists to cover
# webhook-delivery lag and the card-retry window — nothing else — so it has to
# stay small *relative to the period it follows*. Three days is 10% of a month
# and under 1% of a year, but 43% of a week: on a weekly plan it would hand a
# lapsed subscriber ten days of access for one charge, and — because
# campaign_plan_source() (092) reads paid status through the same window —
# keep them eligible for the following week's draw as well. One day still
# covers webhook lag, which is the only thing the window is for.
#
# These numbers MUST stay in step with expire_lapsed_subscriptions() (051) and
# campaign_grace_days() (095), or the cron, the campaign dashboard and
# read-time enforcement will disagree about who is still paid.
CYCLE_GRACE_DAYS: dict[str, int] = {"weekly": 1, "monthly": 3, "yearly": 3}

# The monthly window, still the default wherever no cycle is known.
SUBSCRIPTION_GRACE = timedelta(days=CYCLE_GRACE_DAYS[DEFAULT_BILLING_CYCLE])


def normalize_cycle(billing_cycle: Optional[str]) -> str:
    """
    Coerce a stored or serialized cycle to one this module knows about.

    Falls back to monthly rather than raising: an unrecognised value means
    older data or a newer writer, and the monthly window is the safe,
    historically-correct answer for both.
    """
    return billing_cycle if billing_cycle in CYCLE_PERIOD_DAYS else DEFAULT_BILLING_CYCLE


def period_days_for(billing_cycle: Optional[str]) -> int:
    """Length of one paid period, in days, for a billing cycle."""
    return CYCLE_PERIOD_DAYS[normalize_cycle(billing_cycle)]


def period_delta_for(billing_cycle: Optional[str]) -> timedelta:
    """Length of one paid period for a billing cycle."""
    return timedelta(days=period_days_for(billing_cycle))


def grace_for(billing_cycle: Optional[str]) -> timedelta:
    """Post-expiry grace window for a billing cycle."""
    return timedelta(days=CYCLE_GRACE_DAYS[normalize_cycle(billing_cycle)])


def is_period_expired(
    current_period_end: Optional[str],
    *,
    now: Optional[datetime] = None,
    billing_cycle: Optional[str] = None,
    grace: Optional[timedelta] = None,
) -> bool:
    """
    True when a subscription's paid period (plus grace) has already ended.

    Auto-renewal (Flutterwave charge.completed / Play RENEWED) always pushes
    current_period_end into the future *before* the old period lapses, so a
    timestamp older than now-grace means no active paid period is on record —
    regardless of whether a renewal webhook was ever delivered.

    The grace window is derived from ``billing_cycle`` (see CYCLE_GRACE_DAYS);
    pass ``grace`` to override it outright. Omitting both keeps the monthly
    window, which is what every pre-weekly caller assumed.
    """
    if not current_period_end:
        return False
    window = grace if grace is not None else grace_for(billing_cycle)
    ref = (now or datetime.now(timezone.utc)) - window
    try:
        end = datetime.fromisoformat(current_period_end.replace("Z", "+00:00"))
    except (ValueError, AttributeError):
        # Unparseable timestamp — fail open (don't revoke on bad data).
        return False
    if end.tzinfo is None:
        end = end.replace(tzinfo=timezone.utc)
    return end < ref


# Tier unlocked by referral bonus days (migration 091). Bonus time is stored in
# referral_accounts.bonus_pro_until, deliberately NOT in current_period_end —
# the Flutterwave renewal webhook overwrites that column on every charge and
# would erase the bonus.
BONUS_PLAN = "premium"

# How many days a recorded streak loss stays restorable — 1 means "recorded
# today or yesterday", i.e. the 48-hour window the restore sheet promises.
# Must equal streak_restore_window_days() in migration 101.
STREAK_RESTORE_WINDOW_DAYS = 1


def is_bonus_active(
    bonus_pro_until: Optional[str],
    *,
    now: Optional[datetime] = None,
) -> bool:
    """True while the user has referral bonus days left to burn."""
    if not bonus_pro_until:
        return False
    try:
        until = datetime.fromisoformat(bonus_pro_until.replace("Z", "+00:00"))
    except (ValueError, AttributeError):
        # Unparseable timestamp — fail closed. Unlike is_period_expired, which
        # fails open to avoid revoking access someone paid for, a bad value
        # here would hand out paid access nobody paid for.
        return False
    if until.tzinfo is None:
        until = until.replace(tzinfo=timezone.utc)
    return until > (now or datetime.now(timezone.utc))


def effective_plan(
    plan: str,
    plan_status: str,
    current_period_end: Optional[str],
    *,
    bonus_pro_until: Optional[str] = None,
    billing_cycle: Optional[str] = None,
    now: Optional[datetime] = None,
) -> tuple[str, str]:
    """
    Collapse a lapsed paid plan to free at read time, then layer referral days
    on top.

    The hourly expire_lapsed_subscriptions() cron writes the same downgrade to
    the DB, but this guard makes enforcement correct the moment the grace window
    passes — closing the gap where a missed or late webhook would otherwise keep
    paid access alive.

    Referral bonus days (091) are a fallback, never an override: a live paid
    plan always wins, so a subscriber is never silently moved onto the bonus
    tier. The bonus only speaks when there is no valid paid period — which is
    also why grant_bonus_pro_days() stacks days from current_period_end
    onwards, so a subscriber's days aren't burning while they're already paid.

    ``billing_cycle`` selects the grace window; a weekly plan gets a much
    shorter one than a monthly plan (see CYCLE_GRACE_DAYS). Omitting it keeps
    the monthly window.

    Returns (effective_plan, effective_status).
    """
    if plan != "free" and not is_period_expired(
        current_period_end, now=now, billing_cycle=billing_cycle
    ):
        return plan, plan_status
    if is_bonus_active(bonus_pro_until, now=now):
        return BONUS_PLAN, "active"
    if plan == "free":
        return plan, plan_status
    return "free", "expired"


async def fetch_bonus_pro_until(user_id: str, sb: AClient) -> Optional[str]:
    """
    Read the user's referral bonus expiry, or None.

    Swallows every error on purpose: this runs on the quota path, and the
    Railway backend can deploy before migration 091 lands. A missing table must
    degrade to "no bonus", never take down uploads and generation — the same
    reasoning as the select("*") note in fetch_usage below.
    """
    try:
        res = await sb.table("referral_accounts") \
            .select("bonus_pro_until") \
            .eq("user_id", user_id) \
            .maybe_single() \
            .execute()
        return (getattr(res, "data", None) or {}).get("bonus_pro_until")
    except Exception:
        return None

# ─────────────────────────────────────────────
# Types
# ─────────────────────────────────────────────

UpgradeReason = Literal[
    "file_too_large",
    "upload_limit",
    "mcq_limit",
    "flashcard_limit",
    "fill_blank_limit",
    "chat_limit",
    "topic_quiz_limit",
    "difficulty_locked",
    "usmle_locked",
    "youtube_locked",
    "export_locked",
    "share_locked",
    "analytics_locked",
    "streak_freeze_locked",
    "streak_restore_locked",
    "exam_simulation_locked",
    "note_minutes_limit",
    "clinical_case_limit",
]


@dataclass
class PlanLimits:
    plan: str
    plan_status: str
    uploads_per_month: int
    max_file_size_mb: int
    mcq_per_doc: int
    flashcard_per_doc: int
    fill_blank_per_doc: int
    chat_messages_per_day: int
    topic_quizzes_per_month: int
    can_set_difficulty: bool
    can_usmle_mode: bool
    can_youtube_import: bool
    can_export: bool
    can_send_shared_sets: bool
    streak_freezes_per_month: int
    streak_restores_per_month: int
    has_analytics: bool
    has_offline_mode: bool
    has_exam_simulation: bool
    note_minutes_per_month: int = 30
    clinical_cases_per_month: int = 0
    # current usage
    uploads_used: int = 0
    chat_used: int = 0
    topic_quizzes_used: int = 0
    note_seconds_used: int = 0
    clinical_cases_used: int = 0


def _default_plan_row(plan_id: str) -> dict:
    if plan_id == "premium":
        return {
            "uploads_per_month": -1,
            "max_file_size_mb": 100,
            "mcq_per_doc": 200,
            "flashcard_per_doc": 150,
            "fill_blank_per_doc": 100,
            "chat_messages_per_day": -1,
            "topic_quizzes_per_month": -1,
            "can_set_difficulty": True,
            "can_usmle_mode": True,
            "can_youtube_import": True,
            "can_export": True,
            "can_send_shared_sets": True,
            "streak_freezes_per_month": 5,
            "streak_restores_per_month": 5,
            "has_analytics": True,
            "has_offline_mode": True,
            "has_exam_simulation": True,
            "note_minutes_per_month": 1800,
            "clinical_cases_per_month": 12,
        }
    if plan_id == "standard":
        return {
            "uploads_per_month": 25,
            "max_file_size_mb": 25,
            "mcq_per_doc": 50,
            "flashcard_per_doc": 50,
            "fill_blank_per_doc": 25,
            "chat_messages_per_day": 50,
            "topic_quizzes_per_month": 30,
            "can_set_difficulty": True,
            "can_usmle_mode": False,
            "can_youtube_import": True,
            "can_export": True,
            "can_send_shared_sets": True,
            "streak_freezes_per_month": 2,
            "streak_restores_per_month": 1,
            "has_analytics": True,
            "has_offline_mode": False,
            "has_exam_simulation": False,
            "note_minutes_per_month": 600,
            "clinical_cases_per_month": 4,
        }
    return {
        "uploads_per_month": 3,
        "max_file_size_mb": 5,
        "mcq_per_doc": 15,
        "flashcard_per_doc": 10,
        "fill_blank_per_doc": 10,
        "chat_messages_per_day": 6,
        "topic_quizzes_per_month": 5,
        "can_set_difficulty": False,
        "can_usmle_mode": False,
        "can_youtube_import": False,
        "can_export": False,
        "can_send_shared_sets": False,
        "streak_freezes_per_month": 0,
        "streak_restores_per_month": 0,
        "has_analytics": False,
        "has_offline_mode": False,
        "has_exam_simulation": False,
        "note_minutes_per_month": 30,
        "clinical_cases_per_month": 1,
    }


def _upgrade_error(reason: UpgradeReason, message: str, required_plan: str = "standard") -> HTTPException:
    """
    Returns HTTP 402 with a structured body the Flutter app can parse
    to show the correct paywall screen.
    """
    return HTTPException(
        status_code=status.HTTP_402_PAYMENT_REQUIRED,
        detail={
            "code": "upgrade_required",
            "reason": reason,
            "message": message,
            "required_plan": required_plan,
        },
    )


# ─────────────────────────────────────────────
# Core fetch
# ─────────────────────────────────────────────

async def get_plan_limits(user_id: str, sb: AClient) -> PlanLimits:
    """
    Fetch plan limits + current month usage in two parallel queries.
    Returns a PlanLimits dataclass ready for enforcement checks.
    """
    import asyncio

    async def fetch_profile():
        # billing_cycle (095) is read separately from the rest so a backend
        # deployed ahead of its migration degrades to the monthly grace window
        # instead of 400-ing the whole quota check — the same reasoning as the
        # select("*") note in fetch_usage below, which this path cannot use
        # because it needs a single row by id.
        try:
            return await sb.table("profiles") \
                .select(
                    "plan, plan_status, flw_subscription_id, "
                    "current_period_end, billing_cycle"
                ) \
                .eq("id", user_id) \
                .single() \
                .execute()
        except Exception:
            return await sb.table("profiles") \
                .select("plan, plan_status, flw_subscription_id, current_period_end") \
                .eq("id", user_id) \
                .single() \
                .execute()

    async def fetch_plan(plan_id: str):
        return await sb.table("subscription_plans") \
            .select("*") \
            .eq("id", plan_id) \
            .single() \
            .execute()

    async def fetch_usage():
        # select("*") rather than naming columns: this runs on every quota
        # check, so a column the deployed code knows about but the database
        # has not been migrated for yet would 400 here and take down uploads,
        # generation and chat together. Reading whatever exists and defaulting
        # the rest keeps a mis-ordered deploy from becoming an outage.
        from datetime import date
        month = date.today().replace(day=1).isoformat()
        return await sb.table("usage_tracking") \
            .select("*") \
            .eq("user_id", user_id) \
            .eq("month", month) \
            .maybe_single() \
            .execute()

    # Both feed effective_plan(), so they have to resolve before the plan row
    # can be fetched — hence a separate gather from the one below.
    profile_res, bonus_until = await asyncio.gather(
        fetch_profile(),
        fetch_bonus_pro_until(user_id, sb),
    )
    profile = profile_res.data

    if not profile:
        # New user — default to free
        profile = {"plan": "free", "plan_status": "active"}

    # Treat a lapsed paid plan as free immediately, before enforcing any quota,
    # then let any referral bonus days (091) stand in for a paid plan.
    plan_id, plan_status = effective_plan(
        profile.get("plan", "free"),
        profile.get("plan_status", "active"),
        profile.get("current_period_end"),
        bonus_pro_until=bonus_until,
        billing_cycle=profile.get("billing_cycle"),
    )

    # Fetch plan details and usage in parallel
    plan_res, usage_res = await asyncio.gather(
        fetch_plan(plan_id),
        fetch_usage(),
    )

    p = getattr(plan_res, "data", None) or _default_plan_row(plan_id)
    u = getattr(usage_res, "data", None) or {}

    return PlanLimits(
        plan=plan_id,
        plan_status=plan_status,
        uploads_per_month=p["uploads_per_month"],
        max_file_size_mb=p["max_file_size_mb"],
        mcq_per_doc=p["mcq_per_doc"],
        flashcard_per_doc=p["flashcard_per_doc"],
        fill_blank_per_doc=p["fill_blank_per_doc"],
        chat_messages_per_day=p["chat_messages_per_day"],
        # .get(): the Railway backend can deploy before migration 075 lands,
        # and a stale subscription_plans row must not 500 every quota check.
        topic_quizzes_per_month=p.get(
            "topic_quizzes_per_month",
            _default_plan_row(plan_id)["topic_quizzes_per_month"],
        ),
        # .get(): same pre-migration guard as topic_quizzes_per_month above.
        clinical_cases_per_month=p.get(
            "clinical_cases_per_month",
            _default_plan_row(plan_id)["clinical_cases_per_month"],
        ),
        can_set_difficulty=p["can_set_difficulty"],
        can_usmle_mode=p["can_usmle_mode"],
        # .get(): same pre-migration guard as topic_quizzes_per_month above —
        # the backend can deploy before migration 084 lands.
        can_youtube_import=p.get(
            "can_youtube_import",
            _default_plan_row(plan_id)["can_youtube_import"],
        ),
        can_export=p["can_export"],
        can_send_shared_sets=p["can_send_shared_sets"],
        streak_freezes_per_month=p["streak_freezes_per_month"],
        # .get(): same pre-migration guard as above — the backend can
        # deploy before migration 101 lands.
        streak_restores_per_month=p.get(
            "streak_restores_per_month",
            _default_plan_row(plan_id)["streak_restores_per_month"],
        ),
        has_analytics=p["has_analytics"],
        has_offline_mode=p["has_offline_mode"],
        has_exam_simulation=p["has_exam_simulation"],
        # .get(): same pre-migration guard as above — the backend can deploy
        # before migration 105 lands.
        note_minutes_per_month=p.get(
            "note_minutes_per_month",
            _default_plan_row(plan_id)["note_minutes_per_month"],
        ),
        uploads_used=u.get("uploads_used", 0),
        chat_used=u.get("chat_messages_used", 0),
        topic_quizzes_used=u.get("topic_quizzes_used", 0) or 0,
        clinical_cases_used=u.get("clinical_cases_used", 0) or 0,
        note_seconds_used=u.get("note_seconds_used", 0) or 0,
    )


# ─────────────────────────────────────────────
# Enforcement checks (raise HTTP 402 on violation)
# ─────────────────────────────────────────────

def enforce_file_size(limits: PlanLimits, file_size_mb: float) -> None:
    if file_size_mb > limits.max_file_size_mb:
        next_plan = "standard" if limits.plan == "free" else "premium"
        next_limit = 25 if limits.plan == "free" else 100
        raise _upgrade_error(
            "file_too_large",
            f"File is {file_size_mb:.1f}MB. Your {limits.plan} plan supports up to "
            f"{limits.max_file_size_mb}MB. Upgrade to {next_plan} for up to {next_limit}MB.",
            required_plan=next_plan,
        )


def enforce_upload_quota(limits: PlanLimits) -> None:
    cap = limits.uploads_per_month
    # -1 means unlimited (premium internal 100 cap handled in migration)
    if cap != -1 and limits.uploads_used >= cap:
        raise _upgrade_error(
            "upload_limit",
            f"You've used all {cap} uploads this month. "
            f"Upgrade to get more uploads.",
            required_plan="standard" if limits.plan == "free" else "premium",
        )


def enforce_mcq_count(limits: PlanLimits, requested: int) -> int:
    """Returns the allowed count (clamped to plan limit)."""
    return min(requested, limits.mcq_per_doc)


def enforce_flashcard_count(limits: PlanLimits, requested: int) -> int:
    return min(requested, limits.flashcard_per_doc)


def enforce_fill_blank_count(limits: PlanLimits, requested: int) -> int:
    return min(requested, limits.fill_blank_per_doc)


def enforce_chat_quota(limits: PlanLimits) -> None:
    cap = limits.chat_messages_per_day
    if cap != -1 and limits.chat_used >= cap:
        next_plan = "premium" if limits.plan == "standard" else "standard"
        next_limit = "unlimited" if limits.plan == "standard" else "6"
        raise _upgrade_error(
            "chat_limit",
            f"You've used all {cap} chat prompt{'s' if cap != 1 else ''} on the "
            f"{limits.plan.title()} plan. Upgrade to {next_plan.title()} for "
            f"{next_limit} prompts.",
            required_plan=next_plan,
        )


def enforce_topic_quiz_quota(limits: PlanLimits) -> None:
    """Topic quizzes need no upload, so they need their own ceiling.

    Without this a free user gets unlimited AI generation and never meets the
    upload paywall at all.
    """
    cap = limits.topic_quizzes_per_month
    if cap != -1 and limits.topic_quizzes_used >= cap:
        next_plan = "standard" if limits.plan == "free" else "premium"
        next_limit = "30" if limits.plan == "free" else "unlimited"
        raise _upgrade_error(
            "topic_quiz_limit",
            f"You've used all {cap} topic quizzes this month on the "
            f"{limits.plan.title()} plan. Upgrade to {next_plan.title()} for "
            f"{next_limit} — or upload your notes to quiz from your own syllabus.",
            required_plan=next_plan,
        )


def enforce_clinical_case_quota(limits: PlanLimits) -> None:
    """Clinical case sessions are the most expensive thing in the app.

    Unlike topic quizzes, where the quota exists to stop a free user routing
    around the upload paywall, this one is also a margin control: the session is
    conversational, so Deepgram streams the student's speech in by the minute
    and Aura reads the patient's replies back. Pre-generated audio takes the
    common path to free, but the student's own speech is metered whatever we do.

    Charged ONCE, at session start, and nowhere else. A 402 forty minutes into a
    clerking would destroy forty minutes of work; runtime cost is bounded by the
    circuit breakers on the session row instead.
    """
    cap = limits.clinical_cases_per_month
    if cap != -1 and limits.clinical_cases_used >= cap:
        next_plan = "standard" if limits.plan == "free" else "premium"
        next_limit = "4" if limits.plan == "free" else "12"
        used = "your free case" if cap == 1 else f"all {cap} cases"
        raise _upgrade_error(
            "clinical_case_limit",
            f"You've used {used} this month on the {limits.plan.title()} plan. "
            f"Upgrade to {next_plan.title()} for {next_limit} clinical cases a month.",
            required_plan=next_plan,
        )


def can_verify_questions(limits: PlanLimits) -> bool:
    """Whether this plan gets the LLM critic pass over generated MCQs.

    The critic costs an extra model call per batch, so it's a paid-plan
    benefit. Unlike the enforce_* helpers this never raises — free users still
    get questions, just without the second opinion.
    """
    return limits.plan != "free"


def enforce_difficulty(limits: PlanLimits) -> None:
    if not limits.can_set_difficulty:
        raise _upgrade_error(
            "difficulty_locked",
            "Custom difficulty is available on Standard and Premium plans.",
            required_plan="standard",
        )


def enforce_usmle_mode(limits: PlanLimits) -> None:
    if not limits.can_usmle_mode:
        raise _upgrade_error(
            "usmle_locked",
            "USMLE clinical case questions are a Premium feature. "
            "Turn your lecture notes into board-style questions.",
            required_plan="premium",
        )


def enforce_youtube_import(limits: PlanLimits) -> None:
    """Gate materials created from a YouTube link.

    Transcribing a video is the most expensive import we run, so questions and
    summaries from YouTube are paid-only. Other link kinds (webpage, Google
    Docs/Slides, direct audio/video) stay open on Free.
    """
    if not limits.can_youtube_import:
        raise _upgrade_error(
            "youtube_locked",
            "Turning YouTube videos into questions and summaries is available "
            "on Standard and Premium plans.",
            required_plan="standard",
        )


def enforce_note_minutes(limits: PlanLimits, requested_seconds: int) -> None:
    """Gate a recording on the minutes it will consume.

    Metered in minutes rather than uploads because that is how transcription is
    billed — a three-hour lecture and a thirty-second one cost wildly different
    amounts and neither maps onto the upload count.

    Checked against the duration the *device* declares, before anything has
    been spent. The ledger is corrected to the provider's own measurement once
    the transcript lands (see _transcribe_note). Declared-first is what lets a
    student find out they are over the cap before they record, rather than
    after a five-minute upload on bad wifi that was always going to be refused.
    """
    cap = limits.note_minutes_per_month
    if cap == -1:
        return

    used_minutes = limits.note_seconds_used / 60.0
    if used_minutes + (requested_seconds / 60.0) > cap:
        remaining = max(0, int(cap - used_minutes))
        next_plan = "standard" if limits.plan == "free" else "premium"
        raise _upgrade_error(
            "note_minutes_limit",
            f"You have {remaining} of {cap} recording minutes left this month. "
            f"Upgrade to {next_plan.title()} to keep recording.",
            required_plan=next_plan,
        )


def enforce_export(limits: PlanLimits) -> None:
    if not limits.can_export:
        raise _upgrade_error(
            "export_locked",
            "Exporting study sets is available on Standard and Premium plans.",
            required_plan="standard",
        )


def enforce_share(limits: PlanLimits) -> None:
    if not limits.can_send_shared_sets:
        raise _upgrade_error(
            "share_locked",
            "Sending shared study sets is a Standard feature.",
            required_plan="standard",
        )
