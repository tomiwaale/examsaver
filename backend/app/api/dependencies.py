"""
FastAPI dependencies for authentication and plan enforcement.

Usage:
    @router.post("/upload")
    async def upload(current_user: AuthUser = Depends(get_current_user)):
        ...
"""
from __future__ import annotations

import jwt
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel
from typing import Optional

from app.core.config import settings
from supabase import acreate_client

_bearer = HTTPBearer()


class AuthUser(BaseModel):
    """Decoded JWT claims — safe to trust after signature verification."""
    id: str          # Supabase user UUID
    email: Optional[str] = None
    role: str = "authenticated"


async def get_current_user(
    credentials: HTTPAuthorizationCredentials = Depends(_bearer),
) -> AuthUser:
    """
    Validate the Supabase JWT from the Authorization: Bearer <token> header.

    Supabase JWTs are signed with the project's JWT secret (same value as
    SUPABASE_SERVICE_ROLE_KEY's signing secret, exposed as SUPABASE_JWT_SECRET).
    We decode without hitting Supabase's API — purely local verification.
    """
    token = credentials.credentials
    try:
        # Fast path for projects still using local HS256 verification.
        payload = jwt.decode(
            token,
            settings.supabase_jwt_secret,
            algorithms=["HS256"],
            audience="authenticated",
        )
    except jwt.ExpiredSignatureError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Token has expired",
            headers={"WWW-Authenticate": "Bearer"},
        )
    except jwt.InvalidTokenError:
        # Fallback for projects using asymmetric signing or rotated JWT config.
        try:
            sb = await acreate_client(
                settings.supabase_url,
                settings.supabase_service_role_key,
            )
            user_response = await sb.auth.get_user(token)
            user = user_response.user if user_response else None
        except Exception as exc:
            detail = "Invalid token"
            if _looks_like_backend_config_error(exc):
                detail = (
                    "Backend auth is misconfigured. "
                    "Check SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, and "
                    "SUPABASE_JWT_SECRET in backend/.env."
                )
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR
                if detail != "Invalid token"
                else status.HTTP_401_UNAUTHORIZED,
                detail=detail,
                headers={"WWW-Authenticate": "Bearer"},
            )

        if not user:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Invalid token",
                headers={"WWW-Authenticate": "Bearer"},
            )

        return AuthUser(
            id=user.id,
            email=getattr(user, "email", None),
            role=getattr(user, "role", "authenticated") or "authenticated",
        )

    user_id = payload.get("sub")
    if not user_id:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Token missing subject claim",
        )

    return AuthUser(
        id=user_id,
        email=payload.get("email"),
        role=payload.get("role", "authenticated"),
    )


def _looks_like_backend_config_error(exc: Exception) -> bool:
    message = str(exc).lower()
    return any(
        marker in message
        for marker in (
            "your_project",
            "your_service_role_key",
            "invalid url",
            "name or service not known",
            "nodename nor servname provided",
            "temporary failure in name resolution",
        )
    )
