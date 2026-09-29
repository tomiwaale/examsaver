"""
FastAPI dependencies for authentication and plan enforcement.

Usage:
    @router.post("/upload")
    async def upload(current_user: AuthUser = Depends(get_current_user)):
        ...
"""
from __future__ import annotations

import logging

import jwt
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from gotrue.errors import AuthRetryableError
from pydantic import BaseModel
from typing import Optional

from app.core.config import settings
from app.core.signing_keys import signing_key
from app.core.supabase_client import get_supabase

logger = logging.getLogger(__name__)

_bearer = HTTPBearer()

# Algorithms a Supabase project signs access tokens with once it has moved to
# asymmetric keys. HS256 is the legacy shared-secret scheme, handled apart.
_ASYMMETRIC_ALGORITHMS = {"ES256", "RS256"}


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

    Checked here, with no network call, whenever we can: ES256 tokens — what the
    project issues now — against its public signing keys, and legacy HS256 ones
    against SUPABASE_JWT_SECRET. Anything we cannot settle locally goes to
    Supabase Auth, as every token used to, so this is never stricter than
    before — except that an expired token now says so, which is what the app
    keys its refresh-and-resend on.
    """
    token = credentials.credentials
    payload: Optional[dict] = None
    try:
        payload = await _verify_locally(token)
    except jwt.ExpiredSignatureError:
        # Raised only after the signature checked out: one of ours, just old.
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Token has expired",
            headers={"WWW-Authenticate": "Bearer"},
        )
    except Exception as exc:
        logger.warning("Token not verifiable locally (%s); asking Supabase Auth", _describe(exc))

    if payload is None:
        # Outside the `except` on purpose: anything raised in there would be
        # chained to the local failure, and the logs would name the wrong cause.
        return await _verify_with_supabase(token)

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


async def _verify_locally(token: str) -> dict:
    header = jwt.get_unverified_header(token)
    alg = header.get("alg")

    if alg == "HS256":
        return jwt.decode(
            token,
            settings.supabase_jwt_secret,
            algorithms=["HS256"],
            audience="authenticated",
        )
    if alg not in _ASYMMETRIC_ALGORITHMS:
        raise jwt.InvalidAlgorithmError(f"Unexpected token algorithm {alg!r}")

    key = await signing_key(header.get("kid"))
    # HS256 is deliberately absent here: with a public key on hand, accepting
    # it would let a token signed using that public key as an HMAC secret pass
    # (algorithm confusion). PyJWT also refuses a key of the wrong type, so an
    # EC key cannot be made to verify RS256.
    return jwt.decode(
        token,
        key.key,
        algorithms=sorted(_ASYMMETRIC_ALGORITHMS),
        audience="authenticated",
    )


async def _verify_with_supabase(token: str) -> AuthUser:
    try:
        sb = await get_supabase()
        try:
            user_response = await sb.auth.get_user(token)
        except AuthRetryableError as exc:
            # One more go: the failures seen so far were single blips, and a
            # 503 costs the user a whole screen.
            logger.warning("Supabase Auth unavailable (%s); trying once more", _describe(exc))
            user_response = await sb.auth.get_user(token)
        user = user_response.user if user_response else None
    except AuthRetryableError as exc:
        # Supabase unreachable or overloaded. Not the token's fault, and a 401
        # here would send the user to log in again for nothing.
        logger.warning("Supabase Auth unavailable while checking a token: %s", _describe(exc))
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Could not verify your session right now. Please try again.",
        )
    except Exception as exc:
        if _looks_like_backend_config_error(exc):
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail=(
                    "Backend auth is misconfigured. "
                    "Check SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, and "
                    "SUPABASE_JWT_SECRET in backend/.env."
                ),
                headers={"WWW-Authenticate": "Bearer"},
            )
        logger.warning("Supabase Auth rejected a token: %s", _describe(exc))
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid token",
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


def _describe(exc: BaseException) -> str:
    """`Type: message`, and what it came from.

    httpx timeouts stringify to an empty string, and gotrue wraps them in an
    AuthRetryableError that repeats that empty message — which is how a startup
    failure reached the logs as "unavailable while checking a token: " and
    nothing else.
    """
    def name(e: BaseException) -> str:
        message = str(e).strip()
        return f"{type(e).__name__}: {message}" if message else type(e).__name__

    cause = exc.__cause__ or exc.__context__
    return f"{name(exc)} (from {name(cause)})" if cause is not None else name(exc)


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
