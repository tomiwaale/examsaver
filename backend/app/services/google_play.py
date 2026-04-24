"""
Google Play Developer API — subscription purchase verification.

Usage:
  result = await verify_subscription(
      service_account_json=settings.google_play_service_account_json,
      package_name=settings.google_play_package_name,
      product_id="quizify_standard_monthly",
      purchase_token="<token from Flutter>",
  )

The service account must have the 'View financial data' permission granted
in Google Play Console → Setup → API access.
"""
from __future__ import annotations

import asyncio
import json
from datetime import datetime, timezone
from pathlib import Path

import httpx

_SUBSCRIPTIONS_URL = (
    "https://androidpublisher.googleapis.com/androidpublisher/v3"
    "/applications/{package}/purchases/subscriptions/{product}/tokens/{token}"
)
_SCOPE = "https://www.googleapis.com/auth/androidpublisher"


class PlayVerificationError(Exception):
    pass


async def verify_subscription(
    *,
    service_account_json: str,
    package_name: str,
    product_id: str,
    purchase_token: str,
) -> dict:
    """
    Verifies a Play Billing subscription purchase token against Google's API.

    Returns a dict with:
      is_active (bool), plan (str), billing_cycle (str),
      expires_at (datetime | None), order_id (str | None),
      payment_state (int), auto_renewing (bool)

    Raises PlayVerificationError on auth or API failure.
    """
    access_token = await _get_access_token(service_account_json)

    url = _SUBSCRIPTIONS_URL.format(
        package=package_name,
        product=product_id,
        token=purchase_token,
    )

    async with httpx.AsyncClient(timeout=10) as client:
        resp = await client.get(
            url,
            headers={"Authorization": f"Bearer {access_token}"},
        )

    if resp.status_code == 404:
        raise PlayVerificationError("Purchase token not found or already consumed.")
    if resp.status_code != 200:
        raise PlayVerificationError(
            f"Play API returned {resp.status_code}: {resp.text[:300]}"
        )

    data = resp.json()

    # paymentState: 0=pending, 1=payment received, 2=free trial, 3=deferred upgrade
    payment_state = data.get("paymentState")
    is_active = payment_state in (1, 2)

    expiry_ms = int(data.get("expiryTimeMillis") or 0)
    expires_at = (
        datetime.fromtimestamp(expiry_ms / 1000, tz=timezone.utc)
        if expiry_ms
        else None
    )

    plan, cycle = _parse_product_id(product_id)

    return {
        "is_active": is_active,
        "plan": plan,
        "billing_cycle": cycle,
        "expires_at": expires_at,
        "order_id": data.get("orderId"),
        "payment_state": payment_state,
        "auto_renewing": data.get("autoRenewing", False),
    }


async def _get_access_token(service_account_json: str) -> str:
    """
    Exchanges service account credentials for a short-lived OAuth2 access token.
    The credential refresh is CPU-bound (RSA signing), so it runs in a thread pool.
    """
    try:
        from google.oauth2 import service_account  # type: ignore[import]
        import google.auth.transport.requests as google_requests  # type: ignore[import]

        info = json.loads(service_account_json)
        creds = service_account.Credentials.from_service_account_info(
            info, scopes=[_SCOPE]
        )
        # Refresh is synchronous (RSA sign + token endpoint), run off the event loop.
        await asyncio.to_thread(creds.refresh, google_requests.Request())
        return creds.token
    except Exception as exc:
        raise PlayVerificationError(
            f"Could not obtain Google access token: {exc}"
        ) from exc


def _parse_product_id(product_id: str) -> tuple[str, str]:
    """
    'quizify_standard_monthly' → ('standard', 'monthly')
    'quizify_premium_yearly'   → ('premium',  'yearly')
    Falls back to ('standard', 'monthly') for unrecognised formats.
    """
    parts = product_id.split("_")
    if len(parts) >= 3:
        return parts[1], parts[2]
    return "standard", "monthly"


def load_service_account_json(json_str: str, file_path: str) -> str:
    """
    Returns a service account JSON string from either an env-var string or a file.
    Follows the same dual-source pattern as firebase credentials in config.py.
    """
    if json_str.strip():
        return json_str

    path = Path(file_path)
    if path.exists():
        return path.read_text()

    return ""
