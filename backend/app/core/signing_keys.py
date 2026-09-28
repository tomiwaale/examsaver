"""
The Supabase project's public signing keys, for checking access tokens here.

The project signs access tokens with ES256, and the auth check only knew HS256,
so every request fell through to asking Supabase Auth over the network. That
cost a round trip per request, and every way it could fail — a network blip, or
a token that had simply expired — came back as the same bare "Invalid token".

The keys are public (`/auth/v1/.well-known/jwks.json`) and change only when the
project rotates them, so they are cached for ten minutes. A token naming a key
we have not seen triggers an early refetch, at most once per 30 s, so a stream
of made-up `kid`s cannot become a stream of requests to Supabase.

No lock around the fetch: two requests racing to refresh just fetch the same
public document twice, which is cheaper than a loop-bound lock (see
supabase_client.py on why those misbehave under 3.9).
"""
from __future__ import annotations

import logging
import time
from typing import Optional

import httpx
import jwt

from app.core.config import settings

logger = logging.getLogger(__name__)

_TTL_SECONDS = 600
_MIN_REFETCH_SECONDS = 30
_FETCH_TIMEOUT_SECONDS = 5

_keys: dict[str, jwt.PyJWK] = {}
_fetched_at: Optional[float] = None    # last successful fetch
_attempted_at: Optional[float] = None  # last attempt, whether or not it worked


async def _fetch() -> dict[str, jwt.PyJWK]:
    url = f"{settings.supabase_url.rstrip('/')}/auth/v1/.well-known/jwks.json"
    async with httpx.AsyncClient(timeout=_FETCH_TIMEOUT_SECONDS) as client:
        response = await client.get(url)
        response.raise_for_status()
    key_set = jwt.PyJWKSet.from_dict(response.json())
    return {key.key_id: key for key in key_set.keys if key.key_id}


async def signing_key(kid: Optional[str]) -> jwt.PyJWK:
    """The public key a token names in its `kid` header.

    Raises `jwt.InvalidTokenError` when the project has no such key, and
    whatever the fetch raised when the keys could not be loaded at all.
    """
    global _keys, _fetched_at, _attempted_at

    now = time.monotonic()
    stale = _fetched_at is None or now - _fetched_at > _TTL_SECONDS
    unknown = kid not in _keys
    may_fetch = _attempted_at is None or now - _attempted_at > _MIN_REFETCH_SECONDS

    if (stale or unknown) and may_fetch:
        _attempted_at = now
        try:
            _keys = await _fetch()
            _fetched_at = now
        except Exception:
            if unknown:
                raise
            # Supabase briefly unreachable: the cached keys are still the right
            # ones unless the project rotated them in the last few minutes.
            logger.warning(
                "Could not refresh Supabase signing keys; using cached ones",
                exc_info=True,
            )

    key = _keys.get(kid) if kid else None
    if key is None:
        raise jwt.InvalidTokenError(f"No Supabase signing key with kid={kid!r}")
    return key
