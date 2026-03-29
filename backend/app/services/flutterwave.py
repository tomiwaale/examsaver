"""
Flutterwave payment service.

Handles:
  - Creating hosted payment links (first charge + card tokenization)
  - Charging saved card tokens for renewals
  - Verifying transactions
  - Creating/managing subscription plans on FLW
"""
from __future__ import annotations

import hashlib
import hmac
import uuid
from typing import Any, Optional

import httpx

from app.core.config import settings

# ─────────────────────────────────────────────
# Plan → Flutterwave plan mapping
# Amounts must match what's in subscription_plans table
# ─────────────────────────────────────────────

PLAN_PRICES: dict[str, dict[str, Any]] = {
    "standard": {
        "NGN": {"amount": 3500,  "currency": "NGN"},
        "USD": {"amount": 6.99,  "currency": "USD"},
        "GBP": {"amount": 5.49,  "currency": "GBP"},
        "KES": {"amount": 899,   "currency": "KES"},
        "GHS": {"amount": 99,    "currency": "GHS"},
    },
    "premium": {
        "NGN": {"amount": 6500,  "currency": "NGN"},
        "USD": {"amount": 14.99, "currency": "USD"},
        "GBP": {"amount": 11.99, "currency": "GBP"},
        "KES": {"amount": 1799,  "currency": "KES"},
        "GHS": {"amount": 199,   "currency": "GHS"},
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


def _headers() -> dict[str, str]:
    return {
        "Authorization": f"Bearer {settings.flutterwave_secret_key}",
        "Content-Type": "application/json",
    }


async def create_payment_link(
    *,
    user_id: str,
    email: str,
    name: str,
    plan: str,            # 'standard' | 'premium'
    billing_cycle: str,   # 'monthly' | 'yearly'
    currency: str,        # 'NGN' | 'USD' etc
    redirect_url: str,
    meta: Optional[dict] = None,
) -> dict[str, Any]:
    """
    Create a Flutterwave hosted payment link.
    On success the user is redirected to redirect_url with ?tx_ref=...&status=successful
    The response.meta.authorization.card_token is stored for recurring charges.
    """
    prices = PLAN_PRICES_YEARLY if billing_cycle == "yearly" else PLAN_PRICES
    price_info = prices.get(plan, {}).get(currency)

    if not price_info:
        # Fallback to USD
        price_info = prices[plan]["USD"]

    tx_ref = f"quizify-{user_id[:8]}-{uuid.uuid4().hex[:8]}"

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
            "title": "Quizify",
            "description": f"Quizify {plan.capitalize()} — {billing_cycle}",
            "logo": f"{settings.app_base_url}/assets/logo.png",
        },
        "meta": {
            "user_id": user_id,
            "plan": plan,
            "billing_cycle": billing_cycle,
            **(meta or {}),
        },
    }

    async with httpx.AsyncClient() as client:
        res = await client.post(
            f"{settings.flutterwave_base_url}/payments",
            json=payload,
            headers=_headers(),
            timeout=15,
        )
        res.raise_for_status()
        data = res.json()

    return {
        "tx_ref": tx_ref,
        "payment_link": data["data"]["link"],
        "amount": price_info["amount"],
        "currency": price_info["currency"],
    }


async def verify_transaction(tx_id: str) -> dict[str, Any]:
    """
    Verify a completed transaction by FLW transaction ID.
    Returns the full transaction object from Flutterwave.
    """
    async with httpx.AsyncClient() as client:
        res = await client.get(
            f"{settings.flutterwave_base_url}/transactions/{tx_id}/verify",
            headers=_headers(),
            timeout=15,
        )
        res.raise_for_status()
        return res.json()["data"]


async def charge_saved_card(
    *,
    card_token: str,
    email: str,
    amount: float,
    currency: str,
    tx_ref: str,
    narration: str = "Quizify subscription renewal",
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

    async with httpx.AsyncClient() as client:
        res = await client.post(
            f"{settings.flutterwave_base_url}/tokenized-charges",
            json=payload,
            headers=_headers(),
            timeout=15,
        )
        res.raise_for_status()
        return res.json()


def verify_webhook_signature(payload_bytes: bytes, signature: str) -> bool:
    """
    Verify Flutterwave webhook signature.
    FLW sends verif-hash header — compare against our secret hash.
    """
    return hmac.compare_digest(signature, settings.flutterwave_webhook_hash)
