"""
Notification routes
  POST /api/v1/notifications/token          — register / refresh a device token
  DELETE /api/v1/notifications/token        — remove a device token on logout
  PUT  /api/v1/notifications/preferences    — update notification preferences
  GET  /api/v1/notifications/preferences    — get notification preferences
  POST /api/v1/notifications/test           — send a test push (dev only)
"""

from __future__ import annotations

import logging
from typing import Literal

from fastapi import APIRouter, HTTPException, status
from pydantic import BaseModel, field_validator

from app.core.config import settings
from app.services.notification_service import send_notification

logger = logging.getLogger(__name__)
router = APIRouter()

# ── Shared Supabase client (service role) ────────────────────────────────────
from supabase import create_client, Client as SupabaseClient

def _supabase() -> SupabaseClient:
    return create_client(settings.supabase_url, settings.supabase_service_role_key)


# ── Schemas ──────────────────────────────────────────────────────────────────

class RegisterTokenRequest(BaseModel):
    user_id: str
    token: str
    platform: Literal["android", "ios", "web"]


class RemoveTokenRequest(BaseModel):
    user_id: str
    token: str


class NotificationPreferences(BaseModel):
    push_enabled: bool = True
    daily_reminder: bool = True
    streak_alerts: bool = True
    friend_activity: bool = False
    review_reminders: bool = True


class UpdatePreferencesRequest(BaseModel):
    user_id: str
    preferences: NotificationPreferences


class TestNotificationRequest(BaseModel):
    user_id: str
    title: str = "Test notification"
    body: str = "Push notifications are working!"


# ── Endpoints ────────────────────────────────────────────────────────────────

@router.post("/token", status_code=status.HTTP_204_NO_CONTENT)
async def register_token(req: RegisterTokenRequest):
    """Upsert a device FCM token for a user (called on app start / login)."""
    try:
        _supabase().table("device_tokens").upsert(
            {
                "user_id": req.user_id,
                "token": req.token,
                "platform": req.platform,
            },
            on_conflict="user_id,token",
        ).execute()
    except Exception as exc:
        logger.error("Failed to upsert device token: %s", exc)
        raise HTTPException(status_code=500, detail="Could not register token")


@router.delete("/token", status_code=status.HTTP_204_NO_CONTENT)
async def remove_token(req: RemoveTokenRequest):
    """Remove a device token on logout or permission revoked."""
    try:
        _supabase().table("device_tokens").delete().match(
            {"user_id": req.user_id, "token": req.token}
        ).execute()
    except Exception as exc:
        logger.error("Failed to delete device token: %s", exc)
        raise HTTPException(status_code=500, detail="Could not remove token")


@router.put("/preferences", status_code=status.HTTP_204_NO_CONTENT)
async def update_preferences(req: UpdatePreferencesRequest):
    """Persist notification preferences to the user's profile."""
    try:
        _supabase().table("profiles").update(
            {"notification_preferences": req.preferences.model_dump()}
        ).eq("id", req.user_id).execute()
    except Exception as exc:
        logger.error("Failed to update notification preferences: %s", exc)
        raise HTTPException(status_code=500, detail="Could not update preferences")


@router.get("/preferences/{user_id}")
async def get_preferences(user_id: str) -> NotificationPreferences:
    """Fetch notification preferences for a user."""
    try:
        res = (
            _supabase()
            .table("profiles")
            .select("notification_preferences")
            .eq("id", user_id)
            .single()
            .execute()
        )
        if not res.data:
            raise HTTPException(status_code=404, detail="User not found")
        prefs = res.data.get("notification_preferences") or {}
        return NotificationPreferences(**prefs)
    except HTTPException:
        raise
    except Exception as exc:
        logger.error("Failed to fetch preferences: %s", exc)
        raise HTTPException(status_code=500, detail="Could not fetch preferences")


@router.post("/test", status_code=status.HTTP_200_OK)
async def send_test_notification(req: TestNotificationRequest):
    """
    Send a test push to all registered tokens for a user.
    Useful during development — remove or guard with admin check in production.
    """
    if settings.app_env == "production":
        raise HTTPException(status_code=403, detail="Not available in production")

    try:
        res = (
            _supabase()
            .table("device_tokens")
            .select("token")
            .eq("user_id", req.user_id)
            .execute()
        )
        tokens: list[str] = [r["token"] for r in (res.data or [])]
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Could not fetch tokens: {exc}")

    if not tokens:
        raise HTTPException(status_code=404, detail="No device tokens found for user")

    results = []
    for token in tokens:
        ok = await send_notification(
            token=token,
            title=req.title,
            body=req.body,
            data={"type": "test"},
        )
        results.append({"token": token[:12] + "...", "success": ok})

    return {"sent": len(results), "results": results}
