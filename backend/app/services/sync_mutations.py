"""Idempotency keys for mutations replayed from a device's offline queue.

A premium user who studies without a connection queues each review locally and
sends it when the network comes back. That introduces a case the online-only
app never had: the server applies a write, the response is lost in transit, and
the device — unable to tell "never arrived" from "arrived, answer lost" — sends
it again. Without a guard the user is credited the XP, the streak day and the
review event twice.

Every replayable endpoint therefore claims the client's mutation id before
doing any work. The claim is an insert against a primary key, so the database
decides the race and two concurrent replays of the same id cannot both win.

See migration 099.
"""
from __future__ import annotations

import logging
from typing import Any, Optional

logger = logging.getLogger(__name__)

# Postgres unique_violation — the id has been applied before.
_UNIQUE_VIOLATION = "23505"


async def claim_mutation(
    sb: Any,
    *,
    user_id: str,
    client_mutation_id: Optional[str],
    kind: str,
) -> bool:
    """Reserve ``client_mutation_id`` for ``user_id``.

    Returns True when this call owns the mutation and should do the work, and
    False when it has already been applied and the caller should return its
    success response without repeating anything.

    A request with no id — every request from a client that predates offline
    support — is always allowed through, which keeps this transparent to the
    online path.

    Fails open. If the bookkeeping insert breaks for a reason that is not a
    duplicate, the write proceeds: losing a review outright is a worse outcome
    for the user than the small chance of counting one twice.
    """
    if not client_mutation_id:
        return True

    try:
        await sb.table("sync_mutations").insert(
            {
                "user_id": user_id,
                "client_mutation_id": client_mutation_id,
                "kind": kind,
            }
        ).execute()
        return True
    except Exception as exc:  # noqa: BLE001 - the driver's error type varies
        if _is_duplicate(exc):
            logger.info(
                "Skipping already-applied %s mutation %s", kind, client_mutation_id
            )
            return False
        logger.warning(
            "Could not record idempotency key for %s (%s) — applying anyway: %s",
            kind,
            client_mutation_id,
            exc,
        )
        return True


def _is_duplicate(exc: Exception) -> bool:
    code = getattr(exc, "code", None)
    if code == _UNIQUE_VIOLATION:
        return True
    # postgrest-py surfaces the body as a dict on some versions and a string on
    # others, so fall back to matching what Postgres prints.
    details = getattr(exc, "details", "") or ""
    message = f"{details} {exc}".lower()
    return _UNIQUE_VIOLATION in message or "duplicate key value" in message
