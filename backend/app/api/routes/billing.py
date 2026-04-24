"""
Billing routes — Flutterwave checkout, verification, webhook, and status.

Endpoints:
  POST /api/v1/billing/checkout      → create payment link
  POST /api/v1/billing/verify        → verify payment after redirect
  POST /api/v1/billing/webhook       → Flutterwave webhook (no auth)
  GET  /api/v1/billing/status        → current plan + usage for user
  POST /api/v1/billing/cancel        → cancel subscription
"""
from __future__ import annotations

import uuid
from datetime import datetime, timedelta, timezone
from typing import Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Request, status
from pydantic import BaseModel
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services import flutterwave as flw
from app.services import google_play as play
from app.services.google_play import load_service_account_json

router = APIRouter()


# ─────────────────────────────────────────────
# Request / Response models
# ─────────────────────────────────────────────

class CheckoutRequest(BaseModel):
    plan: str             # 'standard' | 'premium'
    billing_cycle: str    # 'monthly' | 'yearly'
    currency: str = "NGN"


class VerifyRequest(BaseModel):
    tx_ref: str
    tx_id: str            # Flutterwave transaction ID from redirect params


class CancelRequest(BaseModel):
    reason: Optional[str] = None


class VerifyPlayRequest(BaseModel):
    purchase_token: str
    product_id: str


def _raise_flutterwave_http_error(exc: flw.FlutterwaveError) -> None:
    if isinstance(exc, flw.FlutterwaveConfigError):
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, str(exc)) from exc

    raise HTTPException(status.HTTP_502_BAD_GATEWAY, str(exc)) from exc


# ─────────────────────────────────────────────
# POST /checkout — create Flutterwave payment link
# ─────────────────────────────────────────────

@router.post("/checkout")
async def create_checkout(
    body: CheckoutRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    if body.plan not in ("standard", "premium"):
        raise HTTPException(400, "Invalid plan. Must be 'standard' or 'premium'.")
    if body.billing_cycle not in ("monthly", "yearly"):
        raise HTTPException(400, "Invalid billing_cycle. Must be 'monthly' or 'yearly'.")

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    # Fetch user profile for name/email
    profile_res = await sb.table("profiles") \
        .select("display_name, email") \
        .eq("id", current_user.id) \
        .single() \
        .execute()
    profile = profile_res.data

    redirect_url = f"{settings.app_base_url}/billing/callback"

    try:
        result = await flw.create_payment_link(
            user_id=current_user.id,
            email=profile["email"],
            name=profile["display_name"],
            plan=body.plan,
            billing_cycle=body.billing_cycle,
            currency=body.currency,
            redirect_url=redirect_url,
        )
    except flw.FlutterwaveError as exc:
        _raise_flutterwave_http_error(exc)

    return result


# ─────────────────────────────────────────────
# POST /verify — verify payment after redirect
# ─────────────────────────────────────────────

@router.post("/verify")
async def verify_payment(
    body: VerifyRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    try:
        tx = await flw.verify_transaction(body.tx_id)
    except flw.FlutterwaveError as exc:
        _raise_flutterwave_http_error(exc)

    # Validate the transaction belongs to this user
    meta = tx.get("meta", {}) or {}
    if meta.get("user_id") != current_user.id:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Transaction does not belong to this user.")

    if tx.get("status") != "successful":
        raise HTTPException(status.HTTP_402_PAYMENT_REQUIRED, "Payment was not successful.")

    if tx.get("tx_ref") != body.tx_ref:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Transaction reference mismatch.")

    plan = meta.get("plan")
    billing_cycle = meta.get("billing_cycle", "monthly")
    card_token = tx.get("card", {}).get("token")
    flw_customer_id = str(tx.get("customer", {}).get("id", ""))
    currency = tx.get("currency", "NGN")
    amount = tx.get("amount", 0)

    now = datetime.now(timezone.utc)
    period_days = 365 if billing_cycle == "yearly" else 31
    period_end = now + timedelta(days=period_days)

    # Check if this is a trial-eligible upgrade
    is_trial = plan == "premium"
    trial_end = (now + timedelta(days=7)) if is_trial else None

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    # Fetch old plan for event log
    old_profile = await sb.table("profiles") \
        .select("plan") \
        .eq("id", current_user.id) \
        .single() \
        .execute()
    old_plan = old_profile.data.get("plan", "free") if old_profile.data else "free"

    # Update profile
    update_payload: dict = {
        "plan": plan,
        "plan_status": "trialing" if is_trial else "active",
        "billing_currency": currency,
        "flw_customer_id": flw_customer_id,
        "flw_card_token": card_token,
        "current_period_start": now.isoformat(),
        "current_period_end": period_end.isoformat(),
        "plan_changed_at": now.isoformat(),
    }
    if trial_end:
        update_payload["trial_ends_at"] = trial_end.isoformat()

    await sb.table("profiles").update(update_payload).eq("id", current_user.id).execute()

    # Log billing event
    event_type = "plan_upgraded" if old_plan != "free" else "subscription_created"
    await sb.table("billing_events").insert({
        "user_id": current_user.id,
        "event_type": event_type,
        "from_plan": old_plan,
        "to_plan": plan,
        "amount": amount,
        "currency": currency,
        "flw_tx_ref": body.tx_ref,
        "flw_tx_id": body.tx_id,
        "metadata": {"billing_cycle": billing_cycle},
    }).execute()

    return {
        "success": True,
        "plan": plan,
        "plan_status": "trialing" if is_trial else "active",
        "current_period_end": period_end.isoformat(),
        "trial_ends_at": trial_end.isoformat() if trial_end else None,
    }


# ─────────────────────────────────────────────
# POST /webhook — Flutterwave webhook (no JWT auth)
# ─────────────────────────────────────────────

@router.post("/webhook")
async def flutterwave_webhook(
    request: Request,
    verif_hash: str = Header(None, alias="verif-hash"),
):
    """
    Receives events from Flutterwave:
      - charge.completed → subscription renewal confirmed
      - subscription.cancelled → mark plan as cancelled
    """
    body_bytes = await request.body()

    if not flw.verify_webhook_signature(body_bytes, verif_hash or ""):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid webhook signature.")

    payload = await request.json()
    event = payload.get("event")
    data = payload.get("data", {})

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    if event == "charge.completed":
        await _handle_charge_completed(data, sb)
    elif event == "subscription.cancelled":
        await _handle_subscription_cancelled(data, sb)

    return {"status": "ok"}


async def _handle_charge_completed(data: dict, sb) -> None:
    """Handle successful recurring charge — extend subscription period."""
    meta = data.get("meta", {}) or {}
    user_id = meta.get("user_id")
    if not user_id:
        return  # Can't identify user — skip

    status_val = data.get("status")
    if status_val != "successful":
        # Payment failed — mark as past_due
        await sb.table("profiles").update({"plan_status": "past_due"}).eq("id", user_id).execute()
        await sb.table("billing_events").insert({
            "user_id": user_id,
            "event_type": "payment_failed",
            "flw_tx_ref": data.get("tx_ref"),
            "flw_tx_id": str(data.get("id", "")),
            "amount": data.get("amount"),
            "currency": data.get("currency"),
            "metadata": {"event": "charge.completed", "status": status_val},
        }).execute()
        return

    # Extend subscription period by 31 or 365 days
    billing_cycle = meta.get("billing_cycle", "monthly")
    period_days = 365 if billing_cycle == "yearly" else 31
    now = datetime.now(timezone.utc)
    new_end = now + timedelta(days=period_days)

    await sb.table("profiles").update({
        "plan_status": "active",
        "current_period_start": now.isoformat(),
        "current_period_end": new_end.isoformat(),
    }).eq("id", user_id).execute()

    await sb.table("billing_events").insert({
        "user_id": user_id,
        "event_type": "subscription_renewed",
        "to_plan": meta.get("plan"),
        "amount": data.get("amount"),
        "currency": data.get("currency"),
        "flw_tx_ref": data.get("tx_ref"),
        "flw_tx_id": str(data.get("id", "")),
        "metadata": {"billing_cycle": billing_cycle},
    }).execute()


async def _handle_subscription_cancelled(data: dict, sb) -> None:
    meta = data.get("meta", {}) or {}
    user_id = meta.get("user_id")
    if not user_id:
        return

    await sb.table("profiles").update({
        "plan_status": "cancelled",
    }).eq("id", user_id).execute()

    await sb.table("billing_events").insert({
        "user_id": user_id,
        "event_type": "subscription_cancelled",
        "metadata": data,
    }).execute()


# ─────────────────────────────────────────────
# GET /status — current plan, usage, limits
# ─────────────────────────────────────────────

@router.get("/status")
async def get_billing_status(
    current_user: AuthUser = Depends(get_current_user),
):
    """
    Returns everything the Flutter app needs to render plan state,
    enforce limits client-side, and show the paywall correctly.
    """
    from datetime import date

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    import asyncio

    async def fetch_profile():
        return await sb.table("profiles") \
            .select(
                "plan, plan_status, billing_currency, country_code, "
                "current_period_start, current_period_end, trial_ends_at, plan_changed_at"
            ) \
            .eq("id", current_user.id) \
            .single() \
            .execute()

    async def fetch_usage():
        month = date.today().replace(day=1).isoformat()
        return await sb.table("usage_tracking") \
            .select("uploads_used, chat_messages_used") \
            .eq("user_id", current_user.id) \
            .eq("month", month) \
            .maybe_single() \
            .execute()

    async def fetch_plan(plan_id: str):
        return await sb.table("subscription_plans").select("*").eq("id", plan_id).single().execute()

    profile_res = await fetch_profile()
    profile = profile_res.data or {}
    plan_id = profile.get("plan", "free")

    plan_res, usage_res = await asyncio.gather(
        fetch_plan(plan_id),
        fetch_usage(),
    )

    p = getattr(plan_res, "data", None) or {}
    u = getattr(usage_res, "data", None) or {}

    return {
        "plan": plan_id,
        "plan_status": profile.get("plan_status", "active"),
        "billing_currency": profile.get("billing_currency", "NGN"),
        "country_code": profile.get("country_code", "NG"),
        "current_period_end": profile.get("current_period_end"),
        "trial_ends_at": profile.get("trial_ends_at"),
        "limits": {
            "uploads_per_month": p.get("uploads_per_month", 3),
            "max_file_size_mb": p.get("max_file_size_mb", 5),
            "mcq_per_doc": p.get("mcq_per_doc", 15),
            "flashcard_per_doc": p.get("flashcard_per_doc", 10),
            "fill_blank_per_doc": p.get("fill_blank_per_doc", 10),
            "chat_messages_per_day": p.get("chat_messages_per_day", 10),
            "can_set_difficulty": p.get("can_set_difficulty", False),
            "can_usmle_mode": p.get("can_usmle_mode", False),
            "can_export": p.get("can_export", False),
            "can_send_shared_sets": p.get("can_send_shared_sets", False),
            "streak_freezes_per_month": p.get("streak_freezes_per_month", 0),
            "has_analytics": p.get("has_analytics", False),
            "has_offline_mode": p.get("has_offline_mode", False),
            "has_exam_simulation": p.get("has_exam_simulation", False),
        },
        "usage": {
            "uploads_used": u.get("uploads_used", 0),
            "chat_messages_used": u.get("chat_messages_used", 0),
        },
    }


# ─────────────────────────────────────────────
# POST /cancel
# ─────────────────────────────────────────────

@router.post("/cancel")
async def cancel_subscription(
    body: CancelRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """
    Marks subscription as cancelled. Access continues until current_period_end.
    Actual card charges stop because we won't call charge_saved_card again.
    """
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    profile_res = await sb.table("profiles") \
        .select("plan, plan_status") \
        .eq("id", current_user.id) \
        .single() \
        .execute()
    profile = profile_res.data or {}

    if profile.get("plan") == "free":
        raise HTTPException(400, "No active subscription to cancel.")

    await sb.table("profiles").update({
        "plan_status": "cancelled",
    }).eq("id", current_user.id).execute()

    await sb.table("billing_events").insert({
        "user_id": current_user.id,
        "event_type": "subscription_cancelled",
        "from_plan": profile.get("plan"),
        "metadata": {"reason": body.reason},
    }).execute()

    return {
        "success": True,
        "message": "Subscription cancelled. You'll retain access until your billing period ends.",
    }


# ─────────────────────────────────────────────
# POST /verify-play — verify Google Play purchase
# ─────────────────────────────────────────────

@router.post("/verify-play")
async def verify_play_purchase(
    body: VerifyPlayRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """
    Verifies a Google Play Billing subscription purchase token.
    Called by the Flutter app immediately after a successful Play purchase or restore.
    """
    sa_json = load_service_account_json(
        settings.google_play_service_account_json,
        settings.google_play_service_account_path,
    )
    if not sa_json:
        raise HTTPException(
            status.HTTP_503_SERVICE_UNAVAILABLE,
            "Google Play billing is not configured on this server.",
        )

    try:
        result = await play.verify_subscription(
            service_account_json=sa_json,
            package_name=settings.google_play_package_name,
            product_id=body.product_id,
            purchase_token=body.purchase_token,
        )
    except play.PlayVerificationError as exc:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, str(exc)) from exc

    if not result["is_active"]:
        raise HTTPException(
            status.HTTP_402_PAYMENT_REQUIRED,
            "Subscription is not active on Google Play.",
        )

    plan = result["plan"]
    if plan not in ("standard", "premium"):
        raise HTTPException(status.HTTP_400_BAD_REQUEST, f"Unrecognised plan: {plan}")

    now = datetime.now(timezone.utc)
    expires_at = result["expires_at"] or (now + timedelta(days=31))

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    old_profile = await sb.table("profiles") \
        .select("plan") \
        .eq("id", current_user.id) \
        .single() \
        .execute()
    old_plan = old_profile.data.get("plan", "free") if old_profile.data else "free"

    await sb.table("profiles").update({
        "plan": plan,
        "plan_status": "active",
        "current_period_start": now.isoformat(),
        "current_period_end": expires_at.isoformat(),
        "plan_changed_at": now.isoformat(),
    }).eq("id", current_user.id).execute()

    event_type = "plan_upgraded" if old_plan != "free" else "subscription_created"
    await sb.table("billing_events").insert({
        "user_id": current_user.id,
        "event_type": event_type,
        "from_plan": old_plan,
        "to_plan": plan,
        "metadata": {
            "billing_cycle": result["billing_cycle"],
            "product_id": body.product_id,
            "order_id": result["order_id"],
            "payment_state": result["payment_state"],
            "source": "google_play",
        },
    }).execute()

    return {
        "success": True,
        "plan": plan,
        "plan_status": "active",
        "current_period_end": expires_at.isoformat(),
    }
