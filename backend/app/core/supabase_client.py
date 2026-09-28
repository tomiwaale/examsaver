"""
Shared Supabase clients.

Every route used to build its own client with `acreate_client(...)` per call —
59 call sites, none of them ever closed. Each client carries its own httpx
connection pool, so a single MCQ generation opened five pools (route, material
lookup, subject lookup, and two more in the question-bank thread) and released
none of them. Under sustained traffic those pools stack up against Supabase's
connection ceiling, queries start queueing behind the pooler, and Postgres
cancels them at `statement_timeout` — surfacing as a 57014 on writes that are
themselves trivial, like a one-row insert into `study_sets`.

One client per process fixes that: httpx pools and reuses connections, which is
exactly the behaviour we were throwing away. The credentials are identical at
every call site (service role), so a single instance is a drop-in replacement.

Sharing is safe: the async client is an httpx wrapper built for concurrent use,
and the one auth call we make (`auth.get_user(jwt)`) is stateless when handed an
explicit token — it never mutates the client's session.
"""
from __future__ import annotations

import asyncio
import logging
import random
import threading
from typing import Any, Optional

import httpx

from app.core.config import settings

logger = logging.getLogger(__name__)

_async_client: Optional[Any] = None
_async_client_loop: Optional[Any] = None
_async_lock: Optional[asyncio.Lock] = None

_sync_client: Optional[Any] = None
_sync_lock = threading.Lock()


async def get_supabase() -> Any:
    """The process-wide service-role client. Built once, reused after that.

    Both the client and its lock are tied to the running loop. An
    `asyncio.Lock()` built at import time binds to whatever loop exists then —
    under 3.9 that is not the loop uvicorn goes on to serve from, and the first
    acquire raises "attached to a different loop". The client is loop-bound too
    (httpx holds the connections), so keying on the loop is the honest fix
    rather than a workaround for the lock alone.
    """
    global _async_client, _async_client_loop, _async_lock

    loop = asyncio.get_running_loop()
    if _async_client is not None and _async_client_loop is loop:
        return _async_client

    # No `await` between here and the acquire below, so no other coroutine on
    # this loop can interleave and build a second lock.
    if _async_lock is None or _async_client_loop is not loop:
        _async_lock = asyncio.Lock()
        _async_client_loop = loop
        _async_client = None

    async with _async_lock:
        # Re-check: another coroutine may have built it while we waited.
        if _async_client is None:
            from supabase import acreate_client

            _async_client = await acreate_client(
                settings.supabase_url,
                settings.supabase_service_role_key,
            )
    return _async_client


def get_supabase_sync() -> Any:
    """Blocking sibling of `get_supabase`, for code running in worker threads."""
    global _sync_client
    if _sync_client is not None:
        return _sync_client

    with _sync_lock:
        if _sync_client is None:
            from supabase import create_client

            _sync_client = create_client(
                settings.supabase_url,
                settings.supabase_service_role_key,
            )
    return _sync_client


async def close_supabase() -> None:
    """Release both pools on shutdown so a redeploy doesn't strand connections."""
    global _async_client, _async_client_loop, _sync_client

    client, _async_client = _async_client, None
    _async_client_loop = None
    if client is not None:
        try:
            await client.postgrest.aclose()
        except Exception:
            logger.debug("Async Supabase pool did not close cleanly", exc_info=True)

    client, _sync_client = _sync_client, None
    if client is not None:
        try:
            client.postgrest.aclose()
        except Exception:
            logger.debug("Sync Supabase pool did not close cleanly", exc_info=True)


# ── Transient write failures ─────────────────────────────────────────────────

_MAX_DB_ATTEMPTS = 3
_DB_BASE_BACKOFF = 0.5   # seconds

# Postgres cancels a query at `statement_timeout` with SQLSTATE 57014, which
# PostgREST relays as an APIError rather than a status code. The rest cover a
# pooler dropping the connection mid-flight.
_TRANSIENT_DB_MARKERS = (
    "57014", "canceling statement", "statement timeout",
    "08006", "08003", "connection", "server closed",
    "timeout", "timed out",
    "502", "503", "504", "bad gateway", "unavailable",
)


def _is_transient_db_error(exc: BaseException) -> bool:
    # httpx timeouts and dropped connections often carry no message at all —
    # the ReadTimeout that lost a document's text logged as an empty string —
    # so the type decides for those, not the text.
    if isinstance(exc, httpx.TransportError):
        return True
    message = str(exc).lower()
    return any(marker in message for marker in _TRANSIENT_DB_MARKERS)


async def with_db_retry(op, *, description: str = "database write"):
    """Run an async DB call, retrying the transient failures.

    A quiz costs real Gemini tokens and half a minute of the user's attention
    before it reaches the save. Losing all of that to a one-off statement
    timeout — and returning a 500 for work that actually succeeded — is the
    worst trade in the request. `op` must be idempotent: callers pre-generate
    ids and upsert so that a retry after a lost response cannot double-write.
    """
    last_exc: BaseException | None = None
    for attempt in range(_MAX_DB_ATTEMPTS):
        if attempt:
            wait = _DB_BASE_BACKOFF * (2 ** (attempt - 1))
            wait += random.uniform(0, wait / 2)  # jitter so parallel saves don't sync up
            logger.warning(
                "%s failed (%s) – retrying in %.1fs (attempt %d/%d)",
                description, last_exc, wait, attempt, _MAX_DB_ATTEMPTS - 1,
            )
            await asyncio.sleep(wait)
        try:
            return await op()
        except Exception as exc:
            if not _is_transient_db_error(exc):
                raise
            last_exc = exc

    logger.error("%s failed after %d attempts", description, _MAX_DB_ATTEMPTS)
    raise last_exc
