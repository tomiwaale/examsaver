"""
Flutterwave payment service.

Handles:
  - Creating hosted payment links (first charge + card tokenization)
  - Charging saved card tokens for renewals
  - Verifying transactions
  - Creating/managing subscription plans on FLW
"""
from __future__ import annotations

import hmac
import uuid
from typing import Any, Optional

import httpx

from app.core.config import settings

# ─────────────────────────────────────────────
# Plan → Flutterwave plan mapping
# Amounts must match what's in subscription_plans table
# ─────────────────────────────────────────────

# Nigeria pays in Naira; everyone else pays in USD.
PLAN_PRICES: dict[str, dict[str, Any]] = {
    "standard": {
        "NGN": {"amount": 3500,  "currency": "NGN"},
        "USD": {"amount": 6.99,  "currency": "USD"},
    },
    "premium": {
        "NGN": {"amount": 6500,  "currency": "NGN"},
        "USD": {"amount": 14.99, "currency": "USD"},
    },
}

# Weekly is the campaign entry ticket, and is deliberately the worst value per
# day: it exists to lower the barrier to a first charge, not to undercut the
# monthly plan. Keep weekly * 4 comfortably above the monthly price or the
# monthly plan stops being worth selling.
PLAN_PRICES_WEEKLY: dict[str, dict[str, Any]] = {
    "standard": {
        "NGN": {"amount": 1200,  "currency": "NGN"},
        "USD": {"amount": 2.49,  "currency": "USD"},
    },
    "premium": {
        "NGN": {"amount": 2200,  "currency": "NGN"},
        "USD": {"amount": 4.99,  "currency": "USD"},
    },
}

PLAN_PRICES_YEARLY: dict[str, dict[str, Any]] = {
    "standard": {
        "NGN": {"amount": 28000,  "currency": "NGN"},
        "USD": {"amount": 55.99,  "currency": "USD"},
    },
    "premium": {
        "NGN": {"amount": 52000,  "currency": "NGN"},
        "USD": {"amount": 119.99, "currency": "USD"},
    },
}


# Fallback price tables by cycle, used only when subscription_plans has no
# price configured for the (plan, cycle, currency) being bought.
_FALLBACK_PRICES: dict[str, dict[str, dict[str, Any]]] = {
    "weekly":  PLAN_PRICES_WEEKLY,
    "monthly": PLAN_PRICES,
    "yearly":  PLAN_PRICES_YEARLY,
}


class FlutterwaveError(Exception):
    """Base error for billing provider failures."""


class FlutterwaveConfigError(FlutterwaveError):
    """Raised when local Flutterwave configuration is missing."""


class FlutterwaveAPIError(FlutterwaveError):
    """Raised when Flutterwave rejects a request or is unavailable."""

    def __init__(self, message: str, *, status_code: Optional[int] = None):
        super().__init__(message)
        self.status_code = status_code


def _get_flw_plan_id(plan: str, billing_cycle: str, currency: str) -> Optional[int]:
    """
    Returns the Flutterwave payment plan ID for the given plan/cycle/currency,
    or None if not configured. The plan ID is set on the initial payment link so
    that Flutterwave auto-charges the card on every renewal cycle and fires a
    charge.completed webhook which the /billing/webhook handler processes.
    """
    key = f"flw_plan_{plan}_{billing_cycle}_{currency.lower()}"
    raw = getattr(settings, key, "").strip()
    return int(raw) if raw.isdigit() else None


def _headers() -> dict[str, str]:
    secret_key = settings.flutterwave_secret_key.strip()
    if not secret_key:
        raise FlutterwaveConfigError(
            "Billing is not configured. Set FLUTTERWAVE_SECRET_KEY in backend/.env."
        )
    return {
        "Authorization": f"Bearer {secret_key}",
        "Content-Type": "application/json",
    }


def _extract_provider_message(response: httpx.Response) -> str:
    try:
        payload = response.json()
    except ValueError:
        return response.text.strip()

    if not isinstance(payload, dict):
        return ""

    message = payload.get("message")
    if isinstance(message, str):
        return message.strip()

    error = payload.get("error")
    if isinstance(error, str):
        return error.strip()

    data = payload.get("data")
    if isinstance(data, dict):
        nested_message = data.get("message")
        if isinstance(nested_message, str):
            return nested_message.strip()

    return ""


def _raise_api_error(exc: httpx.HTTPStatusError) -> None:
    status_code = exc.response.status_code
    provider_message = _extract_provider_message(exc.response)

    if status_code == 401:
        message = (
            "Billing provider authentication failed — FLUTTERWAVE_SECRET_KEY is "
            "missing or invalid in the server environment (e.g. Railway variables)."
        )
    elif 400 <= status_code < 500:
        message = provider_message or "Flutterwave rejected the billing request."
    else:
        message = "Flutterwave is unavailable right now. Please try again shortly."

    raise FlutterwaveAPIError(message, status_code=status_code) from exc


async def _request(method: str, path: str, *, timeout: int = 15, **kwargs: Any) -> dict[str, Any]:
    try:
        async with httpx.AsyncClient() as client:
            response = await client.request(
                method,
                f"{settings.flutterwave_base_url}{path}",
                headers=_headers(),
                timeout=timeout,
                **kwargs,
            )
            response.raise_for_status()
            return response.json()
    except httpx.HTTPStatusError as exc:
        _raise_api_error(exc)
    except httpx.RequestError as exc:
        raise FlutterwaveAPIError(
            "Could not reach Flutterwave. Please try again shortly."
        ) from exc


async def create_payment_link(
    *,
    user_id: str,
    email: str,
    name: str,
    plan: str,            # 'standard' | 'premium'
    billing_cycle: str,   # 'weekly' | 'monthly' | 'yearly'
    currency: str,        # 'NGN' | 'USD' etc
    redirect_url: str,
    meta: Optional[dict] = None,
    amount: Optional[float] = None,   # resolved from subscription_plans by the caller
) -> dict[str, Any]:
    """
    Create a Flutterwave hosted payment link.
    On success the user is redirected to redirect_url with ?tx_ref=...&status=successful
    The response.meta.authorization.card_token is stored for recurring charges.

    ``amount`` is the price resolved from the subscription_plans DB table (the
    single source of truth, admin-editable). When it's None — e.g. the row/price
    isn't configured — we fall back to the built-in PLAN_PRICES so checkout never
    breaks on a misconfigured plan.
    """
    norm_currency = currency.upper() if currency.upper() in ("NGN", "USD") else "USD"

    if amount is not None and amount > 0:
        price_info = {"amount": amount, "currency": norm_currency}
    else:
        prices = _FALLBACK_PRICES.get(billing_cycle, PLAN_PRICES)
        price_info = prices.get(plan, {}).get(norm_currency) or prices[plan]["USD"]

    tx_ref = f"quizify-{user_id[:8]}-{uuid.uuid4().hex[:8]}"

    plan_id = _get_flw_plan_id(plan, billing_cycle, price_info["currency"])

    payload = {
        "tx_ref": tx_ref,
        "amount": price_info["amount"],
        "currency": price_info["currency"],
        "redirect_url": redirect_url,
        "payment_options": "card",
        "customer": {
            "email": email,
            "name": name,
        },
        "customizations": {
            "title": "ExamSaver",
            "description": f"ExamSaver {plan.capitalize()} — {billing_cycle}",
            "logo": f"{settings.app_base_url}/assets/logo.png",
        },
        "meta": {
            "user_id": user_id,
            "plan": plan,
            "billing_cycle": billing_cycle,
            **(meta or {}),
        },
    }

    if plan_id:
        payload["payment_plan"] = plan_id

    data = await _request("POST", "/payments", json=payload)

    return {
        "tx_ref": tx_ref,
        "payment_link": data["data"]["link"],
        "amount": price_info["amount"],
        "currency": price_info["currency"],
        "payment_plan_id": plan_id,
    }


async def verify_transaction(tx_id: str) -> dict[str, Any]:
    """
    Verify a completed transaction by FLW transaction ID.
    Returns the full transaction object from Flutterwave.
    """
    data = await _request("GET", f"/transactions/{tx_id}/verify")
    return data["data"]


async def charge_saved_card(
    *,
    card_token: str,
    email: str,
    amount: float,
    currency: str,
    tx_ref: str,
    narration: str = "ExamSaver subscription renewal",
) -> dict[str, Any]:
    """
    Charge a previously tokenized card for subscription renewal.
    Returns the charge response from Flutterwave.
    """
    payload = {
        "token": card_token,
        "email": email,
        "currency": currency,
        "amount": amount,
        "tx_ref": tx_ref,
        "narration": narration,
    }

    return await _request("POST", "/tokenized-charges", json=payload)


async def list_subscriptions(
    *,
    email: Optional[str] = None,
    plan_id: Optional[int] = None,
) -> list[dict[str, Any]]:
    """
    List subscriptions on this account, optionally narrowed by customer email
    or payment plan.

    Flutterwave keys subscriptions to the customer email rather than to
    anything we store, which is why this exists: profiles.flw_subscription_id
    was never populated for anyone who subscribed before we started writing it,
    and those users still need a working cancel.
    """
    params = {k: v for k, v in (("email", email), ("plan", plan_id)) if v}
    data = await _request("GET", "/subscriptions", params=params)
    rows = data.get("data")
    return rows if isinstance(rows, list) else []


async def cancel_subscription(subscription_id: int | str) -> dict[str, Any]:
    """Cancel one Flutterwave subscription so it stops charging the card."""
    return await _request("PUT", f"/subscriptions/{subscription_id}/cancel")


async def cancel_subscriptions_for(email: str) -> list[str]:
    """
    Cancel every active subscription on a customer email. Returns the IDs
    cancelled, in the order they were cancelled.

    Only rows reading 'active' are touched: Flutterwave returns cancelled
    subscriptions from the same endpoint, and re-cancelling one is a 400 that
    would abort the loop before reaching a genuinely live subscription.
    """
    cancelled: list[str] = []
    for sub in await list_subscriptions(email=email):
        if not isinstance(sub, dict):
            continue
        if str(sub.get("status", "")).lower() != "active":
            continue
        sub_id = sub.get("id")
        if sub_id is None:
            continue
        await cancel_subscription(sub_id)
        cancelled.append(str(sub_id))
    return cancelled


def verify_webhook_signature(_payload_bytes: bytes, signature: str) -> bool:
    """
    Verify Flutterwave webhook signature.
    FLW sends verif-hash header — compare against our secret hash.
    """
    return hmac.compare_digest(signature, settings.flutterwave_webhook_hash)
