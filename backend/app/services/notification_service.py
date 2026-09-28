"""
Push notification service — Firebase Cloud Messaging (FCM) via firebase-admin.

Usage:
    from app.services.notification_service import send_notification, send_multicast

    # Single device
    await send_notification(
        token="FCM_DEVICE_TOKEN",
        title="Streak at risk!",
        body="Study today to keep your 7-day streak alive.",
        data={"type": "streak_alert"},
    )

    # Multiple devices
    await send_multicast(
        tokens=["token1", "token2"],
        title="Your friend just finished a quiz!",
        body="...",
    )
"""

from __future__ import annotations

import asyncio
import logging
import os
from functools import lru_cache
from typing import Any, Optional

logger = logging.getLogger(__name__)

# ── Lazy Firebase initialisation ─────────────────────────────────────────────
# We import firebase_admin lazily so that the app can still start (in dev) even
# if firebase-admin is installed but the credentials file is missing.

@lru_cache(maxsize=1)
def _get_fcm_app():
    """Initialise Firebase Admin SDK once and return the messaging module."""
    import json
    import firebase_admin
    from firebase_admin import credentials, messaging

    if not firebase_admin._apps:
        # Prefer inline JSON (for Railway / any cloud host that can't mount files)
        creds_json = os.getenv("FIREBASE_CREDENTIALS_JSON")
        if creds_json:
            cred = credentials.Certificate(json.loads(creds_json))
        else:
            creds_path = os.getenv("FIREBASE_CREDENTIALS_PATH", "./firebase-service-account.json")
            if not os.path.exists(creds_path):
                raise FileNotFoundError(
                    f"Firebase credentials not found at '{creds_path}'. "
                    "Set FIREBASE_CREDENTIALS_JSON (full JSON string) or "
                    "FIREBASE_CREDENTIALS_PATH in your environment."
                )
            cred = credentials.Certificate(creds_path)
        firebase_admin.initialize_app(cred)

    return messaging


WEB_APP_BASE_URL = "https://app.examsaverapp.com"


def _web_link(data: Optional[dict[str, str]]) -> str:
    """URL opened when a web-push notification is clicked."""
    route = (data or {}).get("route", "")
    return f"{WEB_APP_BASE_URL}{route}" if route.startswith("/") else WEB_APP_BASE_URL


# ── Public helpers ────────────────────────────────────────────────────────────

async def send_notification(
    *,
    token: str,
    title: str,
    body: str,
    data: Optional[dict[str, str]] = None,
    image_url: Optional[str] = None,
) -> bool:
    """Send a push notification to a single device token.

    Returns True on success, False on failure (token invalid / quota hit).
    Errors are logged, never raised, so callers don't need try/except.
    """
    try:
        messaging = _get_fcm_app()
        message = messaging.Message(
            notification=messaging.Notification(
                title=title,
                body=body,
                image=image_url,
            ),
            data=data or {},
            token=token,
            android=messaging.AndroidConfig(priority="high"),
            apns=messaging.APNSConfig(
                payload=messaging.APNSPayload(
                    aps=messaging.Aps(sound="default"),
                ),
            ),
            webpush=messaging.WebpushConfig(
                fcm_options=messaging.WebpushFCMOptions(link=_web_link(data)),
            ),
        )
        response = await asyncio.get_event_loop().run_in_executor(
            None, messaging.send, message
        )
        logger.info("FCM sent: %s", response)
        return True
    except Exception as exc:
        logger.warning("FCM send failed (token=%s…): %s", token[:10], exc)
        return False


async def send_multicast(
    *,
    tokens: list[str],
    title: str,
    body: str,
    data: Optional[dict[str, str]] = None,
) -> tuple[int, int]:
    """Send the same notification to multiple device tokens.

    Returns (success_count, failure_count).
    """
    if not tokens:
        return 0, 0

    try:
        messaging = _get_fcm_app()
        message = messaging.MulticastMessage(
            notification=messaging.Notification(title=title, body=body),
            data=data or {},
            tokens=tokens,
            android=messaging.AndroidConfig(priority="high"),
            apns=messaging.APNSConfig(
                payload=messaging.APNSPayload(
                    aps=messaging.Aps(sound="default"),
                ),
            ),
            webpush=messaging.WebpushConfig(
                fcm_options=messaging.WebpushFCMOptions(link=_web_link(data)),
            ),
        )
        response = await asyncio.get_event_loop().run_in_executor(
            None, messaging.send_each_for_multicast, message
        )
        success = response.success_count
        failure = response.failure_count
        logger.info("FCM multicast: %d ok, %d failed", success, failure)
        return success, failure
    except Exception as exc:
        logger.warning("FCM multicast failed: %s", exc)
        return 0, len(tokens)


# ── High-level notification triggers ─────────────────────────────────────────

async def notify_streak_at_risk(
    *,
    supabase_client: Any,
    user_id: str,
    streak_days: int,
) -> bool:
    """Notify a user that their streak is at risk."""
    tokens = _get_user_tokens(supabase_client, user_id)
    if not tokens:
        return False

    # Check user preference
    prefs = _get_user_prefs(supabase_client, user_id)
    if not prefs.get("push_enabled", True) or not prefs.get("streak_alerts", True):
        return False

    results = await asyncio.gather(
        *[
            send_notification(
                token=t,
                title="Streak at risk! 🔥",
                body=f"Study today to keep your {streak_days}-day streak alive.",
                data={"type": "streak_alert"},
            )
            for t in tokens
        ]
    )
    return any(results)


async def notify_friend_activity(
    *,
    supabase_client: Any,
    follower_ids: list[str],
    actor_name: str,
    activity: str,
) -> None:
    """Notify followers about a friend's activity."""
    for follower_id in follower_ids:
        prefs = _get_user_prefs(supabase_client, follower_id)
        if not prefs.get("push_enabled", True) or not prefs.get("friend_activity", False):
            continue
        tokens = _get_user_tokens(supabase_client, follower_id)
        if tokens:
            await send_multicast(
                tokens=tokens,
                title=f"{actor_name} just {activity}",
                body="Open ExamSaver to see what they're up to.",
                data={"type": "friend_activity"},
            )


async def notify_material_ready(
    *,
    supabase_client: Any,
    user_id: str,
    material_id: str,
    title: str,
) -> bool:
    """Tell a user their upload finished processing and is ready to study.

    Processing runs in a background task that can take minutes (OCR on a
    scanned PDF, transcription of a lecture recording), so the user is told
    up front they can leave the upload screen. This is the other half of that
    promise — without it, leaving means never finding out it finished.

    Transactional: it answers something the user started, so it is gated on
    `push_enabled` alone rather than on a notification category.
    """
    if not user_id:
        return False

    prefs = await _get_user_prefs_async(supabase_client, user_id)
    if not prefs.get("push_enabled", True):
        return False

    tokens = await _get_user_tokens_async(supabase_client, user_id)
    if not tokens:
        return False

    label = (title or "Your material").strip()
    sent, _ = await send_multicast(
        tokens=tokens,
        title="Ready to study 📚",
        body=f'"{_ellipsis(label)}" is processed — tap to start practising.',
        data={
            "type": "material_ready",
            "route": f"/materials/{material_id}",
            "material_id": material_id,
        },
    )
    return sent > 0


async def notify_note_ready(
    *,
    supabase_client: Any,
    user_id: str,
    note_id: str,
    title: str,
) -> bool:
    """Tell a student their recording has been transcribed.

    The recording screen tells them they can close the app while it uploads and
    transcribes, which on a bad connection can be a long while. This is what
    closes that loop for anyone who took the advice.

    Transactional, like notify_material_ready: it answers something the user
    started, so it is gated on `push_enabled` alone rather than a category.
    """
    if not user_id:
        return False

    prefs = await _get_user_prefs_async(supabase_client, user_id)
    if not prefs.get("push_enabled", True):
        return False

    tokens = await _get_user_tokens_async(supabase_client, user_id)
    if not tokens:
        return False

    label = (title or "Your recording").strip()
    sent, _ = await send_multicast(
        tokens=tokens,
        title="Your notes are ready 🎙",
        body=f'"{_ellipsis(label)}" has been transcribed — tap to read it back.',
        data={
            "type": "note_ready",
            "route": f"/materials/notes/{note_id}",
            "note_id": note_id,
        },
    )
    return sent > 0


async def notify_material_failed(
    *,
    supabase_client: Any,
    user_id: str,
    material_id: str,
    title: str,
    reason: str,
) -> bool:
    """Tell a user their upload failed, so a long wait can't end in silence.

    [reason] is the same already-friendly copy written to
    `materials.error_message`, so the notification says what the material
    detail screen will say when they open it.
    """
    if not user_id:
        return False

    prefs = await _get_user_prefs_async(supabase_client, user_id)
    if not prefs.get("push_enabled", True):
        return False

    tokens = await _get_user_tokens_async(supabase_client, user_id)
    if not tokens:
        return False

    label = (title or "Your material").strip()
    sent, _ = await send_multicast(
        tokens=tokens,
        title="Upload couldn't be processed",
        body=f'"{_ellipsis(label)}" — {_ellipsis(reason, 90)}',
        data={
            "type": "material_failed",
            "route": f"/materials/{material_id}",
            "material_id": material_id,
        },
    )
    return sent > 0


def _ellipsis(text: str, limit: int = 40) -> str:
    """Trim to [limit] characters so the notification body isn't cut mid-word
    by the OS shade, which truncates without telling the user it did."""
    clean = " ".join((text or "").split())
    return clean if len(clean) <= limit else clean[: limit - 1].rstrip() + "…"


# ── Supabase helpers ──────────────────────────────────────────────────────────

def _get_user_tokens(supabase_client: Any, user_id: str) -> list[str]:
    try:
        res = (
            supabase_client.table("device_tokens")
            .select("token")
            .eq("user_id", user_id)
            .execute()
        )
        return [r["token"] for r in (res.data or [])]
    except Exception as exc:
        logger.warning("Could not fetch tokens for user %s: %s", user_id, exc)
        return []


def _get_user_prefs(supabase_client: Any, user_id: str) -> dict:
    try:
        res = (
            supabase_client.table("profiles")
            .select("notification_preferences")
            .eq("id", user_id)
            .single()
            .execute()
        )
        return res.data.get("notification_preferences", {}) if res.data else {}
    except Exception as exc:
        logger.warning("Could not fetch prefs for user %s: %s", user_id, exc)
        return {}


# ── Async Supabase helpers ────────────────────────────────────────────────────
# The sync helpers above are used by callers holding a get_supabase_sync()
# client. Background document processing uses get_supabase(), where every query
# has to be awaited, so these are the awaiting twins rather than a shared branch.

async def _get_user_tokens_async(supabase_client: Any, user_id: str) -> list[str]:
    try:
        res = await (
            supabase_client.table("device_tokens")
            .select("token")
            .eq("user_id", user_id)
            .execute()
        )
        return [r["token"] for r in (res.data or [])]
    except Exception as exc:
        logger.warning("Could not fetch tokens for user %s: %s", user_id, exc)
        return []


async def _get_user_prefs_async(supabase_client: Any, user_id: str) -> dict:
    try:
        res = await (
            supabase_client.table("profiles")
            .select("notification_preferences")
            .eq("id", user_id)
            .maybe_single()
            .execute()
        )
        if not res or not res.data:
            return {}
        return res.data.get("notification_preferences") or {}
    except Exception as exc:
        logger.warning("Could not fetch prefs for user %s: %s", user_id, exc)
        return {}
