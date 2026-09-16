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

import base64
import json
from datetime import datetime, timedelta, timezone
from typing import Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request, status
from pydantic import BaseModel
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services import flutterwave as flw
from app.services import geo
from app.services import google_play as play
from app.services.google_play import load_service_account_json
from app.services.plan_enforcement import (
    BILLING_CYCLES,
    effective_plan,
    fetch_bonus_pro_until,
    is_bonus_active,
    is_period_expired,
    normalize_cycle,
    period_days_for,
)

router = APIRouter()


async def _assert_no_active_play_sub(sb, user_id: str) -> None:
    """
    Block starting a Flutterwave (web) subscription while a Google Play
    subscription is still live — otherwise the user gets double-charged and we
    end up with two auto-renewing subscriptions the backend can't reconcile.
    Play subscriptions must be cancelled/managed in the Play Store.
    """
    res = await sb.table("profiles") \
        .select("plan, billing_provider, billing_cycle, current_period_end") \
        .eq("id", user_id) \
        .single() \
        .execute()
    p = res.data or {}
    if (
        p.get("billing_provider") == "google_play"
        and p.get("plan", "free") != "free"
        and not is_period_expired(
            p.get("current_period_end"), billing_cycle=p.get("billing_cycle")
        )
    ):
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            "You have an active Google Play subscription. Manage or cancel it in "
            "the Play Store before subscribing on the web.",
        )


def _extract_subscription_id(tx: dict) -> Optional[str]:
    """
    Pull a Flutterwave subscription ID out of a transaction or charge payload,
    if one is there.

    Flutterwave does not reliably expose the subscription on either payload,
    so absence is the normal case and must never raise — this is an
    opportunistic capture, not a contract. When it does land, it saves
    /cancel a round trip through the email lookup, and it self-heals onto
    profiles for users who subscribed before we started writing the column
    at all.
    """
    if not isinstance(tx, dict):
        return None
    for key in ("subscription_id", "subscription"):
        value = tx.get(key)
        if isinstance(value, dict):
            value = value.get("id")
        if isinstance(value, (str, int)) and str(value).strip():
            return str(value).strip()
    return None


async def resolve_plan_amount(
    sb, plan: str, billing_cycle: str, currency: str
) -> tuple[Optional[float], str]:
    """
    Read the price for (plan, billing_cycle, currency) from subscription_plans —
    the single, admin-editable source of truth for pricing.

    Returns (amount, normalized_currency). ``amount`` is None when the price
    isn't configured, so create_payment_link falls back to its built-in default
    and checkout never breaks. Only NGN/USD are priced; anything else bills USD.
    """
    cur = currency.upper() if currency.upper() in ("NGN", "USD") else "USD"
    col = f"{billing_cycle}_price_{cur.lower()}"  # e.g. monthly_price_ngn
    try:
        res = await sb.table("subscription_plans") \
            .select(col) \
            .eq("id", plan) \
            .single() \
            .execute()
    except Exception:
        return None, cur
    val = (res.data or {}).get(col)
    if val is None:
        return None, cur
    try:
        amt = float(val)
    except (TypeError, ValueError):
        return None, cur
    return (amt if amt > 0 else None), cur


async def _resolve_currency(
    request: Request, sb, user_id: str, plan_id: str, profile: dict
) -> tuple[str, str]:
    """
    Decide the (billing_currency, country_code) to report for /status.

    The client's browser locale is an unreliable signal on the web — a Nigerian
    user on an en-US browser resolves to USD — so the server geo-locates free
    users from their request IP instead and is the source of truth. Paid users
    are left untouched: their currency is locked to whatever they were charged.

    Best-effort throughout: if there's no usable client IP or the geo lookup is
    unavailable, we keep the stored value (which defaults to NGN, our primary
    market), so a Nigerian user is never shown USD by mistake and status never
    fails on a geo call.
    """
    stored_currency = profile.get("billing_currency") or geo.DEFAULT_CURRENCY
    stored_country = profile.get("country_code") or "NG"

    if plan_id != "free":
        return stored_currency, stored_country

    ip = geo.client_ip_from_headers(
        request.headers.get("x-forwarded-for"),
        request.headers.get("x-real-ip"),
    )
    country = await geo.country_from_ip(ip) if ip else None
    if not country:
        return stored_currency, stored_country

    currency = geo.currency_for_country(country)
    # Self-heal rows the old browser-locale push mislabelled (e.g. NG user → USD).
    if currency != stored_currency or country != stored_country:
        try:
            await sb.table("profiles").update(
                {"country_code": country, "billing_currency": currency}
            ).eq("id", user_id).execute()
        except Exception:
            pass  # Persisting is an optimization; still report the resolved value.

    return currency, country


# ─────────────────────────────────────────────
# Request / Response models
# ─────────────────────────────────────────────

class CheckoutRequest(BaseModel):
    plan: str             # 'standard' | 'premium'
    billing_cycle: str    # 'weekly' | 'monthly' | 'yearly'
    currency: str = "NGN"


class VerifyRequest(BaseModel):
    tx_ref: str
    tx_id: str            # Flutterwave transaction ID from redirect params


class CancelRequest(BaseModel):
    reason: Optional[str] = None


class ChangePlanRequest(BaseModel):
    plan: str             # 'standard' | 'premium'
    billing_cycle: str    # 'weekly' | 'monthly' | 'yearly'
    currency: str = "NGN"


class PrepareInlineRequest(BaseModel):
    plan: str             # 'standard' | 'premium'
    billing_cycle: str    # 'weekly' | 'monthly' | 'yearly'
    currency: str = "NGN"


class VerifyPlayRequest(BaseModel):
    purchase_token: str
    product_id: str


def _raise_flutterwave_http_error(exc: flw.FlutterwaveError) -> None:
    if isinstance(exc, flw.FlutterwaveConfigError):
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, str(exc)) from exc

    raise HTTPException(status.HTTP_502_BAD_GATEWAY, str(exc)) from exc


# ─────────────────────────────────────────────
# POST /prepare-inline — params for FLW inline JS checkout (web only)
# ─────────────────────────────────────────────

@router.post("/prepare-inline")
async def prepare_inline(
    body: PrepareInlineRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """
    Called by the Flutter web app before opening the Flutterwave inline JS
    popup. Returns the tx_ref, amount, currency, and payment_plan_id so the
    frontend never hard-codes billing amounts or plan IDs.
    Including payment_plan_id in the popup config makes Flutterwave charge the
    card automatically on each renewal cycle.
    """
    if body.plan not in ("standard", "premium"):
        raise HTTPException(400, "Invalid plan.")
    if body.billing_cycle not in BILLING_CYCLES:
        raise HTTPException(400, "Invalid billing_cycle.")

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    await _assert_no_active_play_sub(sb, current_user.id)

    profile_res = await sb.table("profiles") \
        .select("display_name, email") \
        .eq("id", current_user.id) \
        .single() \
        .execute()
    profile = profile_res.data or {}

    # Reuse create_payment_link to generate a consistent tx_ref and resolve
    # the correct amount/currency — we just won't use the hosted link URL.
    redirect_url = f"{settings.app_base_url}/billing/callback"
    amount, currency = await resolve_plan_amount(sb, body.plan, body.billing_cycle, body.currency)
    try:
        result = await flw.create_payment_link(
            user_id=current_user.id,
            email=profile.get("email", ""),
            name=profile.get("display_name", ""),
            plan=body.plan,
            billing_cycle=body.billing_cycle,
            currency=currency,
            redirect_url=redirect_url,
            amount=amount,
        )
    except flw.FlutterwaveError as exc:
        _raise_flutterwave_http_error(exc)

    return {
        "tx_ref": result["tx_ref"],
        "amount": result["amount"],
        "currency": result["currency"],
        "payment_plan_id": result["payment_plan_id"],  # None if not configured
        # Serve the public key from the same account as the (working) secret key
        # so the web inline popup can't be built with a mismatched/placeholder
        # key — "Invalid public key passed" otherwise.
        "public_key": settings.flutterwave_public_key.strip(),
    }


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
    if body.billing_cycle not in BILLING_CYCLES:
        raise HTTPException(
            400, "Invalid billing_cycle. Must be 'weekly', 'monthly' or 'yearly'."
        )

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    await _assert_no_active_play_sub(sb, current_user.id)

    # Fetch user profile for name/email
    profile_res = await sb.table("profiles") \
        .select("display_name, email") \
        .eq("id", current_user.id) \
        .single() \
        .execute()
    profile = profile_res.data

    redirect_url = f"{settings.app_base_url}/billing/callback"

    amount, currency = await resolve_plan_amount(sb, body.plan, body.billing_cycle, body.currency)
    try:
        result = await flw.create_payment_link(
            user_id=current_user.id,
            email=profile["email"],
            name=profile["display_name"],
            plan=body.plan,
            billing_cycle=body.billing_cycle,
            currency=currency,
            redirect_url=redirect_url,
            amount=amount,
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
    period_days = period_days_for(billing_cycle)
    period_end = now + timedelta(days=period_days)

    # Check if this is a trial-eligible upgrade. Weekly is excluded outright:
    # Premium's trial is 7 days and a weekly period is 7 days, so a weekly
    # subscriber would spend their entire paid period in plan_status
    # 'trialing' — which reads as 'trial' to campaign_plan_source() (092) and
    # would lock a paying subscriber out of the draw they paid to enter.
    is_trial = plan == "premium" and billing_cycle != "weekly"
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
        "billing_provider": "flutterwave",
        "flw_customer_id": flw_customer_id,
        "flw_card_token": card_token,
        "billing_cycle": billing_cycle,
        "current_period_start": now.isoformat(),
        "current_period_end": period_end.isoformat(),
        "plan_changed_at": now.isoformat(),
    }
    if trial_end:
        update_payload["trial_ends_at"] = trial_end.isoformat()

    # Capture the subscription FLW will recur against, so /cancel can stop it.
    subscription_id = _extract_subscription_id(tx)
    if subscription_id:
        update_payload["flw_subscription_id"] = subscription_id

    await sb.table("profiles").update(update_payload).eq("id", current_user.id).execute()

    # Log billing event — detect new subscription, upgrade, or downgrade
    plan_order = {"free": 0, "standard": 1, "premium": 2}
    if old_plan == "free":
        event_type = "subscription_created"
    elif plan_order.get(plan, 0) > plan_order.get(old_plan, 0):
        event_type = "plan_upgraded"
    elif plan_order.get(plan, 0) < plan_order.get(old_plan, 0):
        event_type = "plan_downgraded"
    else:
        event_type = "subscription_renewed"

    events = [{
        "user_id": current_user.id,
        "event_type": event_type,
        "from_plan": old_plan,
        "to_plan": plan,
        "amount": amount,
        "currency": currency,
        "flw_tx_ref": body.tx_ref,
        "flw_tx_id": body.tx_id,
        "metadata": {"billing_cycle": billing_cycle},
    }]

    # When switching plans, also record cancellation of the old plan
    if event_type in ("plan_upgraded", "plan_downgraded"):
        events.insert(0, {
            "user_id": current_user.id,
            "event_type": "subscription_cancelled",
            "from_plan": old_plan,
            "metadata": {"reason": "plan_changed"},
        })

    for event in events:
        await sb.table("billing_events").insert(event).execute()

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

    # Extend the subscription by one more period of whatever cycle was bought.
    billing_cycle = meta.get("billing_cycle", "monthly")
    period_days = period_days_for(billing_cycle)
    now = datetime.now(timezone.utc)
    new_end = now + timedelta(days=period_days)

    renewal_update: dict = {
        "plan_status": "active",
        "billing_provider": "flutterwave",
        "billing_cycle": billing_cycle,
        "current_period_start": now.isoformat(),
        "current_period_end": new_end.isoformat(),
    }
    # Restore the plan from the charge meta so a late/retried renewal self-heals
    # a subscription the expiry cron may have already downgraded to free.
    renewal_plan = meta.get("plan")
    if renewal_plan in ("standard", "premium"):
        renewal_update["plan"] = renewal_plan

    # A renewal is the one moment the subscription is provably live, so it is
    # also the best chance to learn its ID for anyone who subscribed before we
    # started recording it.
    renewal_subscription_id = _extract_subscription_id(data)
    if renewal_subscription_id:
        renewal_update["flw_subscription_id"] = renewal_subscription_id

    await sb.table("profiles").update(renewal_update).eq("id", user_id).execute()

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
    request: Request,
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
                "plan, plan_status, billing_currency, country_code, billing_provider, "
                "billing_cycle, current_period_start, current_period_end, "
                "trial_ends_at, plan_changed_at"
            ) \
            .eq("id", current_user.id) \
            .single() \
            .execute()

    async def fetch_usage():
        month = date.today().replace(day=1).isoformat()
        # select("*") on purpose, matching plan_enforcement.fetch_usage: naming
        # columns explicitly means the backend cannot deploy ahead of the
        # migration that adds one. A missing note_seconds_used would 400 this
        # whole request, and /billing/status is what every paywall and limit in
        # the app reads — it would break far more than the feature that added
        # the column.
        return await sb.table("usage_tracking") \
            .select("*") \
            .eq("user_id", current_user.id) \
            .eq("month", month) \
            .maybe_single() \
            .execute()

    async def fetch_plan(plan_id: str):
        return await sb.table("subscription_plans").select("*").eq("id", plan_id).single().execute()

    profile_res, bonus_until = await asyncio.gather(
        fetch_profile(),
        fetch_bonus_pro_until(current_user.id, sb),
    )
    profile = profile_res.data or {}

    # Collapse a lapsed paid plan to free/expired at read time so the client and
    # every quota check see the same effective plan the expiry cron will write,
    # then let referral bonus days (091) stand in for a paid plan.
    plan_id, plan_status = effective_plan(
        profile.get("plan", "free"),
        profile.get("plan_status", "active"),
        profile.get("current_period_end"),
        bonus_pro_until=bonus_until,
        billing_cycle=profile.get("billing_cycle"),
    )

    # Why the client is on this plan. The paywall reads this to show "Premium
    # until <date>, earned from referrals" instead of an upgrade CTA — a user
    # riding bonus days has nothing to buy and should not be nagged.
    # Tested against the RAW plan, not plan_id: effective_plan() has already
    # rewritten plan_id to "premium" for a bonus-riding free user, so keying off
    # it here would label every bonus as "paid".
    if (
        profile.get("plan", "free") != "free"
        and not is_period_expired(
            profile.get("current_period_end"),
            billing_cycle=profile.get("billing_cycle"),
        )
    ):
        plan_source = "paid"
    elif is_bonus_active(bonus_until):
        plan_source = "referral_bonus"
    else:
        plan_source = "none"

    # Resolve billing currency from the client's IP for free users who haven't
    # been geo-located yet. Browser locale is unreliable on the web (a Nigerian
    # user on an en-US browser looked like USD), so the server is authoritative.
    # Paid users keep whatever currency they were charged in — never re-derive.
    billing_currency, country_code = await _resolve_currency(
        request, sb, current_user.id, plan_id, profile
    )

    plan_res, usage_res = await asyncio.gather(
        fetch_plan(plan_id),
        fetch_usage(),
    )

    p = getattr(plan_res, "data", None) or {}
    u = getattr(usage_res, "data", None) or {}

    return {
        "plan": plan_id,
        "plan_status": plan_status,
        "billing_currency": billing_currency,
        "country_code": country_code,
        "billing_provider": profile.get("billing_provider"),
        "current_period_end": profile.get("current_period_end"),
        "trial_ends_at": profile.get("trial_ends_at"),
        "bonus_pro_until": bonus_until,
        "plan_source": plan_source,
        "limits": {
            "uploads_per_month": p.get("uploads_per_month", 3),
            "max_file_size_mb": p.get("max_file_size_mb", 5),
            "mcq_per_doc": p.get("mcq_per_doc", 15),
            "flashcard_per_doc": p.get("flashcard_per_doc", 10),
            "fill_blank_per_doc": p.get("fill_blank_per_doc", 10),
            "chat_messages_per_day": p.get("chat_messages_per_day", 10),
            "can_set_difficulty": p.get("can_set_difficulty", False),
            "can_usmle_mode": p.get("can_usmle_mode", False),
            # Defaults by plan, not to False: before migration 084 lands this
            # would otherwise tell a paid user's app that YouTube is locked
            # while the backend happily accepts the import.
            "can_youtube_import": p.get("can_youtube_import", plan_id != "free"),
            "can_export": p.get("can_export", False),
            "can_send_shared_sets": p.get("can_send_shared_sets", False),
            "streak_freezes_per_month": p.get("streak_freezes_per_month", 0),
            # Default by plan, not to 0: before migration 101 lands this would
            # otherwise hide the restore offer from a paid user whose RPC would
            # have allowed it.
            "streak_restores_per_month": p.get(
                "streak_restores_per_month", 0 if plan_id == "free" else 1
            ),
            "has_analytics": p.get("has_analytics", False),
            "has_offline_mode": p.get("has_offline_mode", False),
            "has_exam_simulation": p.get("has_exam_simulation", False),
            # Default by plan, not to 0: before migration 105 lands this would
            # otherwise tell a paid user they have no recording minutes while
            # the backend would have accepted the upload.
            "note_minutes_per_month": p.get(
                "note_minutes_per_month",
                30 if plan_id == "free" else (600 if plan_id == "standard" else 1800),
            ),
            # Same plan-aware default as above, for the same reason: before
            # migration 108 lands this must not tell a Premium user they have
            # no clinical cases while the backend would have started one.
            "clinical_cases_per_month": p.get(
                "clinical_cases_per_month",
                1 if plan_id == "free" else (4 if plan_id == "standard" else 12),
            ),
        },
        "usage": {
            "uploads_used": u.get("uploads_used", 0),
            "chat_messages_used": u.get("chat_messages_used", 0),
            "note_seconds_used": u.get("note_seconds_used", 0) or 0,
            "clinical_cases_used": u.get("clinical_cases_used", 0) or 0,
        },
    }


# ─────────────────────────────────────────────
# GET /plans — plan prices (admin-editable source of truth) for the paywall
# ─────────────────────────────────────────────

@router.get("/plans")
async def get_plans(current_user: AuthUser = Depends(get_current_user)):
    """
    Returns Standard/Premium prices straight from subscription_plans so the app's
    paywall renders whatever an admin has set, instead of hard-coded numbers.
    """
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)
    res = await sb.table("subscription_plans") \
        .select(
            "id, display_name, weekly_price_ngn, weekly_price_usd, "
            "monthly_price_ngn, monthly_price_usd, "
            "yearly_price_ngn, yearly_price_usd"
        ) \
        .in_("id", ["standard", "premium"]) \
        .execute()
    return {"plans": res.data or []}


# ─────────────────────────────────────────────
# POST /cancel
# ─────────────────────────────────────────────

@router.post("/cancel")
async def cancel_subscription(
    body: CancelRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """
    Cancels the subscription at Flutterwave, then locally. Access continues
    until current_period_end.

    Telling Flutterwave is not optional. Once a payment plan ID is configured
    (FLW_PLAN_*), Flutterwave owns the recurrence and keeps charging the card
    on its own schedule — charge.completed keeps arriving and
    _handle_charge_completed happily extends the period of a user who
    cancelled. A purely local flip would bill people who told us to stop.
    """
    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    profile_res = await sb.table("profiles") \
        .select("plan, plan_status, billing_provider, flw_subscription_id, email") \
        .eq("id", current_user.id) \
        .single() \
        .execute()
    profile = profile_res.data or {}

    if profile.get("plan") == "free":
        raise HTTPException(400, "No active subscription to cancel.")

    # Play subscriptions are Google's to cancel. Flipping plan_status here
    # would stop access in our DB while Google kept billing the card.
    if profile.get("billing_provider") == "google_play":
        raise HTTPException(
            400,
            "This subscription was purchased through Google Play. Cancel it in "
            "the Play Store — Subscriptions — ExamSaver.",
        )

    subscription_id = profile.get("flw_subscription_id")
    email = profile.get("email") or current_user.email
    provider_cancelled = False
    provider_error: Optional[str] = None
    cancelled_ids: list[str] = []

    try:
        if subscription_id:
            await flw.cancel_subscription(subscription_id)
            cancelled_ids = [str(subscription_id)]
        elif email:
            # Nothing recorded — ask Flutterwave what is live on this email.
            cancelled_ids = await flw.cancel_subscriptions_for(email)
        provider_cancelled = bool(cancelled_ids)
    except flw.FlutterwaveError as exc:
        provider_error = str(exc)

    profile_update: dict = {"plan_status": "cancelled"}
    # Remember what we cancelled, so a support query later has an answer.
    if not subscription_id and cancelled_ids:
        profile_update["flw_subscription_id"] = cancelled_ids[0]

    await sb.table("profiles").update(profile_update).eq("id", current_user.id).execute()

    await sb.table("billing_events").insert({
        "user_id": current_user.id,
        "event_type": "subscription_cancelled",
        "from_plan": profile.get("plan"),
        "metadata": {
            "reason": body.reason,
            "provider": "flutterwave",
            "provider_cancelled": provider_cancelled,
            "flw_subscription_ids": cancelled_ids,
            # Present only when the provider call failed. This is the flag to
            # alert on: the user is cancelled here and possibly still billable
            # there, which needs a human in the Flutterwave dashboard.
            **({"provider_cancel_error": provider_error} if provider_error else {}),
        },
    }).execute()

    return {
        "success": True,
        # The local cancellation stands either way. A Flutterwave outage must
        # not be able to keep someone subscribed against their wishes.
        "provider_cancelled": provider_cancelled,
        "message": "Subscription cancelled. You'll retain access until your billing period ends.",
    }


# ─────────────────────────────────────────────
# POST /change-plan — switch between paid plans
# ─────────────────────────────────────────────

@router.post("/change-plan")
async def change_plan(
    body: ChangePlanRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """
    For existing paid subscribers switching between Standard and Premium.
    Validates the switch, logs the intent, and returns a Flutterwave payment
    link. The /verify endpoint finalizes the plan switch once payment completes,
    atomically replacing the old plan.
    """
    if body.plan not in ("standard", "premium"):
        raise HTTPException(400, "Invalid plan. Must be 'standard' or 'premium'.")
    if body.billing_cycle not in BILLING_CYCLES:
        raise HTTPException(
            400, "Invalid billing_cycle. Must be 'weekly', 'monthly' or 'yearly'."
        )

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    await _assert_no_active_play_sub(sb, current_user.id)

    profile_res = await sb.table("profiles") \
        .select("plan, plan_status, display_name, email") \
        .eq("id", current_user.id) \
        .single() \
        .execute()
    profile = profile_res.data or {}
    current_plan = profile.get("plan", "free")

    if current_plan == "free":
        raise HTTPException(400, "No active subscription to change. Use /checkout to subscribe.")
    if current_plan == body.plan:
        raise HTTPException(400, "You are already on this plan.")
    if profile.get("plan_status") == "cancelled":
        raise HTTPException(400, "Your subscription is already cancelled. Use /checkout to resubscribe.")

    redirect_url = f"{settings.app_base_url}/billing/callback"

    amount, currency = await resolve_plan_amount(sb, body.plan, body.billing_cycle, body.currency)
    try:
        result = await flw.create_payment_link(
            user_id=current_user.id,
            email=profile["email"],
            name=profile["display_name"],
            plan=body.plan,
            billing_cycle=body.billing_cycle,
            currency=currency,
            redirect_url=redirect_url,
            amount=amount,
        )
    except flw.FlutterwaveError as exc:
        _raise_flutterwave_http_error(exc)

    plan_order = {"standard": 1, "premium": 2}
    direction = "upgrade" if plan_order.get(body.plan, 0) > plan_order.get(current_plan, 0) else "downgrade"

    await sb.table("billing_events").insert({
        "user_id": current_user.id,
        "event_type": "plan_change_initiated",
        "from_plan": current_plan,
        "to_plan": body.plan,
        "metadata": {
            "billing_cycle": body.billing_cycle,
            "direction": direction,
        },
    }).execute()

    return result


# ─────────────────────────────────────────────
# POST /play-webhook — Google Play RTDN via Pub/Sub
# ─────────────────────────────────────────────

# Notification types from the Play Developer Notifications reference.
_PLAY_NOTIF_RENEWED   = 2
_PLAY_NOTIF_CANCELED  = 3
_PLAY_NOTIF_RECOVERED = 1   # recovered from account hold — treat like renewal
_PLAY_NOTIF_REVOKED   = 12  # refunded; revoke access immediately
_PLAY_NOTIF_EXPIRED   = 13  # subscription period ended without renewal


def _play_renewal_payload(result: dict, now: datetime) -> dict:
    """
    Build the profiles update for a Play renewal (RTDN type 1 or 2).

    Pure, so the cycle arithmetic is testable without a Supabase client.

    billing_cycle is written, not discarded. A renewal that leaves a weekly
    subscriber reading 'monthly' hands them campaign_grace_days('monthly') = 3
    days of grace instead of 1, which is long enough to carry a lapsed weekly
    subscriber into the following week's draw on one charge — exactly the free
    second entry migration 095 exists to prevent.

    The expiry fallback follows the same cycle for the same reason: Google
    normally supplies expiryTimeMillis, and a hardcoded 31 days here would
    quietly reintroduce the bug on the one path where it doesn't.
    """
    cycle = normalize_cycle(result.get("billing_cycle"))
    expires_at = result.get("expires_at") or (now + timedelta(days=period_days_for(cycle)))
    return {
        "plan": result["plan"],
        "plan_status": "active",
        "billing_provider": "google_play",
        "billing_cycle": cycle,
        "current_period_start": now.isoformat(),
        "current_period_end": expires_at.isoformat(),
    }


@router.post("/play-webhook")
async def play_webhook(
    request: Request,
    token: str = Query(default=""),
):
    """
    Receives Google Play Real-time Developer Notifications pushed by Cloud Pub/Sub.

    Setup (one-time):
      1. Create a Pub/Sub topic in Google Cloud and link it in Play Console →
         Monetisation → Real-time developer notifications.
      2. Create a push subscription on that topic with URL:
           https://<your-api>/api/v1/billing/play-webhook?token=<GOOGLE_PLAY_WEBHOOK_TOKEN>
      3. Set GOOGLE_PLAY_WEBHOOK_TOKEN in backend/.env to the same value.
    """
    expected = settings.google_play_webhook_token.strip()
    if not expected or token != expected:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid webhook token.")

    body = await request.json()
    encoded_data = body.get("message", {}).get("data", "")
    if not encoded_data:
        # Pub/Sub test notification — acknowledge immediately.
        return {"status": "ok"}

    try:
        notification = json.loads(base64.b64decode(encoded_data))
    except Exception:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Could not decode Pub/Sub message.")

    sub_notif = notification.get("subscriptionNotification")
    if not sub_notif:
        # Not a subscription event (e.g. one-time product) — ignore.
        return {"status": "ok"}

    notif_type   = sub_notif.get("notificationType")
    purchase_token = sub_notif.get("purchaseToken", "")
    product_id   = sub_notif.get("subscriptionId", "")

    if not purchase_token:
        return {"status": "ok"}

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    # Look up the user by the purchase token stored when they first subscribed.
    event_res = await sb.table("billing_events") \
        .select("user_id") \
        .filter("metadata->>purchase_token", "eq", purchase_token) \
        .filter("metadata->>source", "eq", "google_play") \
        .order("created_at", desc=True) \
        .limit(1) \
        .execute()

    rows = event_res.data or []
    if not rows:
        # Token not in our DB — nothing to update.
        return {"status": "ok"}

    user_id = rows[0]["user_id"]
    now = datetime.now(timezone.utc)

    if notif_type in (_PLAY_NOTIF_RENEWED, _PLAY_NOTIF_RECOVERED):
        # Verify with Google to get the real expiry date.
        sa_json = play.load_service_account_json(
            settings.google_play_service_account_json,
            settings.google_play_service_account_path,
        )
        if not sa_json:
            return {"status": "ok"}  # Can't verify without credentials — skip silently.

        try:
            result = await play.verify_subscription(
                service_account_json=sa_json,
                package_name=settings.google_play_package_name,
                product_id=product_id,
                purchase_token=purchase_token,
            )
        except play.PlayVerificationError:
            return {"status": "ok"}

        update = _play_renewal_payload(result, now)

        await sb.table("profiles").update(update).eq("id", user_id).execute()

        await sb.table("billing_events").insert({
            "user_id": user_id,
            "event_type": "subscription_renewed",
            "to_plan": update["plan"],
            "metadata": {
                "source": "google_play",
                "product_id": product_id,
                "notification_type": notif_type,
                "billing_cycle": update["billing_cycle"],
            },
        }).execute()

    elif notif_type == _PLAY_NOTIF_CANCELED:
        # User cancelled — keep access until period end, stop renewing.
        await sb.table("profiles").update({
            "plan_status": "cancelled",
        }).eq("id", user_id).execute()

        await sb.table("billing_events").insert({
            "user_id": user_id,
            "event_type": "subscription_cancelled",
            "metadata": {"source": "google_play", "notification_type": notif_type},
        }).execute()

    elif notif_type in (_PLAY_NOTIF_REVOKED, _PLAY_NOTIF_EXPIRED):
        # Revoked (refund) or expired — immediately drop to free.
        await sb.table("profiles").update({
            "plan": "free",
            "plan_status": "active",
        }).eq("id", user_id).execute()

        await sb.table("billing_events").insert({
            "user_id": user_id,
            "event_type": "subscription_expired",
            "metadata": {"source": "google_play", "notification_type": notif_type},
        }).execute()

    return {"status": "ok"}


# ─────────────────────────────────────────────
# PATCH /currency — update billing currency (free users only)
# ─────────────────────────────────────────────

class UpdateCurrencyRequest(BaseModel):
    currency: str


@router.patch("/currency")
async def update_billing_currency(
    body: UpdateCurrencyRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """
    Sets the user's billing currency so the paywall shows local prices.
    Only allowed while the user is on the free plan — once they pay,
    the currency is locked to whatever currency Flutterwave or Play charged.
    """
    valid = {"NGN", "USD"}
    if body.currency not in valid:
        raise HTTPException(400, "Currency must be 'NGN' (Nigeria) or 'USD'.")

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    profile_res = await sb.table("profiles") \
        .select("plan") \
        .eq("id", current_user.id) \
        .single() \
        .execute()

    if (profile_res.data or {}).get("plan", "free") != "free":
        raise HTTPException(400, "Currency is locked once you have an active subscription.")

    await sb.table("profiles") \
        .update({"billing_currency": body.currency}) \
        .eq("id", current_user.id) \
        .execute()

    return {"currency": body.currency}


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
        "billing_provider": "google_play",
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
            # Stored so the RTDN webhook can look up this user by purchase token
            # when Google Play sends renewal / cancellation notifications.
            "purchase_token": body.purchase_token,
        },
    }).execute()

    return {
        "success": True,
        "plan": plan,
        "plan_status": "active",
        "current_period_end": expires_at.isoformat(),
    }
