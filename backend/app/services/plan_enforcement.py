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
# Expiry / grace
# ─────────────────────────────────────────────

# Grace window after a paid period ends before paid access is revoked. Covers
# webhook-delivery lag and Flutterwave's card-retry window, and MUST match the
# threshold used by the expire_lapsed_subscriptions() cron (migration 051) so
# read-time enforcement and the DB downgrade agree.
SUBSCRIPTION_GRACE = timedelta(days=3)


def is_period_expired(
    current_period_end: Optional[str],
    *,
    now: Optional[datetime] = None,
    grace: timedelta = SUBSCRIPTION_GRACE,
) -> bool:
    """
    True when a subscription's paid period (plus grace) has already ended.

    Auto-renewal (Flutterwave charge.completed / Play RENEWED) always pushes
    current_period_end into the future *before* the old period lapses, so a
    timestamp older than now-grace means no active paid period is on record —
    regardless of whether a renewal webhook was ever delivered.
    """
    if not current_period_end:
        return False
    ref = (now or datetime.now(timezone.utc)) - grace
    try:
        end = datetime.fromisoformat(current_period_end.replace("Z", "+00:00"))
    except (ValueError, AttributeError):
        # Unparseable timestamp — fail open (don't revoke on bad data).
        return False
    if end.tzinfo is None:
        end = end.replace(tzinfo=timezone.utc)
    return end < ref


def effective_plan(
    plan: str,
    plan_status: str,
    current_period_end: Optional[str],
    *,
    now: Optional[datetime] = None,
) -> tuple[str, str]:
    """
    Collapse a lapsed paid plan to free at read time.

    The hourly expire_lapsed_subscriptions() cron writes the same downgrade to
    the DB, but this guard makes enforcement correct the moment the grace window
    passes — closing the gap where a missed or late webhook would otherwise keep
    paid access alive. Returns (effective_plan, effective_status).
    """
    if plan == "free":
        return plan, plan_status
    if is_period_expired(current_period_end, now=now):
        return "free", "expired"
    return plan, plan_status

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
    "export_locked",
    "share_locked",
    "analytics_locked",
    "streak_freeze_locked",
    "exam_simulation_locked",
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
    can_export: bool
    can_send_shared_sets: bool
    streak_freezes_per_month: int
    has_analytics: bool
    has_offline_mode: bool
    has_exam_simulation: bool
    # current usage
    uploads_used: int = 0
    chat_used: int = 0
    topic_quizzes_used: int = 0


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
            "can_export": True,
            "can_send_shared_sets": True,
            "streak_freezes_per_month": 5,
            "has_analytics": True,
            "has_offline_mode": True,
            "has_exam_simulation": True,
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
            "can_export": True,
            "can_send_shared_sets": True,
            "streak_freezes_per_month": 2,
            "has_analytics": True,
            "has_offline_mode": False,
            "has_exam_simulation": False,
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
        "can_export": False,
        "can_send_shared_sets": False,
        "streak_freezes_per_month": 0,
        "has_analytics": False,
        "has_offline_mode": False,
        "has_exam_simulation": False,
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

    profile_res = await fetch_profile()
    profile = profile_res.data

    if not profile:
        # New user — default to free
        profile = {"plan": "free", "plan_status": "active"}

    # Treat a lapsed paid plan as free immediately, before enforcing any quota.
    plan_id, plan_status = effective_plan(
        profile.get("plan", "free"),
        profile.get("plan_status", "active"),
        profile.get("current_period_end"),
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
        can_set_difficulty=p["can_set_difficulty"],
        can_usmle_mode=p["can_usmle_mode"],
        can_export=p["can_export"],
        can_send_shared_sets=p["can_send_shared_sets"],
        streak_freezes_per_month=p["streak_freezes_per_month"],
        has_analytics=p["has_analytics"],
        has_offline_mode=p["has_offline_mode"],
        has_exam_simulation=p["has_exam_simulation"],
        uploads_used=u.get("uploads_used", 0),
        chat_used=u.get("chat_messages_used", 0),
        topic_quizzes_used=u.get("topic_quizzes_used", 0) or 0,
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
