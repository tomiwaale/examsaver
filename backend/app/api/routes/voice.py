"""
Minting a voice room for a clinical case session.

The browser or the app never holds a Deepgram key, a LiveKit secret, or a Gemini
key. It asks here for a short-lived JWT scoped to one room, and everything that
can spend money happens on the worker.

The room is named for the session, which is what makes the worker stateless:
it reads the session id out of room metadata, loads the session and its PINNED
revision itself, and needs no case knowledge of its own.

Keyterms ride along in the metadata rather than being looked up by the worker.
They are derived from the blueprint at publish time and stored on the revision,
so passing them here means the worker starts Deepgram with the right vocabulary
on its first frame instead of after a round trip.
"""
from __future__ import annotations

import json
import logging
from datetime import timedelta
from typing import Literal, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings

logger = logging.getLogger(__name__)
router = APIRouter()

# Long enough for a full clerking with slack, short enough that a leaked token
# is not a standing invitation.
TOKEN_TTL_SECONDS = 60 * 90


class VoiceToken(BaseModel):
    url: str
    token: str
    room: str
    # Echoed back so the client can show what the recogniser was primed with —
    # useful in the bench and when a student disputes a mis-heard question.
    keyterms: list[str] = []


def _configured() -> bool:
    return bool(settings.livekit_url and settings.livekit_api_key
                and settings.livekit_api_secret)


@router.post("/token/{session_id}", response_model=VoiceToken)
async def mint_voice_token(
    session_id: str,
    act: Literal["clerk", "viva"] = "clerk",
    current_user: AuthUser = Depends(get_current_user),
):
    """A JWT for one room, for one session, for this student.

    Ownership is checked here and not on the worker. The worker trusts the room
    it is dispatched into, so this endpoint is the only thing standing between a
    student and someone else's clerking.
    """
    if not _configured():
        # 503 rather than 500: the feature is unavailable, the request was fine.
        raise HTTPException(status_code=503,
                            detail="Voice is not configured on this server.")

    sb = await acreate_client(settings.supabase_url, settings.supabase_service_role_key)

    res = await sb.table("clinical_case_sessions").select(
        "id, user_id, status, phase, revision_id").eq("id", session_id).limit(1).execute()
    rows = res.data or []
    if not rows or rows[0]["user_id"] != current_user.id:
        # Never confirm that someone else's session exists.
        raise HTTPException(status_code=404, detail="Session not found.")
    session = rows[0]
    if session["status"] != "active":
        raise HTTPException(status_code=409, detail="This session is already finished.")

    rev = await sb.table("clinical_case_revisions").select(
        "keyterms").eq("id", session["revision_id"]).limit(1).execute()
    keyterms = (rev.data[0].get("keyterms") if rev.data else None) or []
    if not isinstance(keyterms, list):
        keyterms = []

    # The act is part of the room name, and deliberately so. A LiveKit room
    # dispatches its agent ONCE, when it is created; rejoining a room whose
    # agent has left gets you an empty room and silence. Clerking and the viva
    # are separate calls with different agents, so they are separate rooms and
    # each gets its own dispatch.
    room = f"{'viva' if act == 'viva' else 'case'}-{session_id}"

    try:
        from livekit import api
    except ImportError:
        logger.error("livekit-api is not installed; voice cannot be minted")
        raise HTTPException(status_code=503,
                            detail="Voice is not configured on this server.")

    metadata = json.dumps({
        "session_id": session_id,
        "user_id": current_user.id,
        "phase": session["phase"],
        # Which examination the worker is joining: the patient being clerked,
        # or the consultant taking the presentation and viva.
        "act": act,
        # Capped: Deepgram allows 100 keyterms and 500 tokens, and the list is
        # already built to that budget, but metadata is not the place to find
        # out it drifted.
        "keyterms": [str(k) for k in keyterms][:100],
    })

    token = (
        api.AccessToken(settings.livekit_api_key, settings.livekit_api_secret)
        .with_identity(f"student-{current_user.id}")
        .with_name("student")
        .with_ttl(timedelta(seconds=TOKEN_TTL_SECONDS))
        .with_grants(api.VideoGrants(
            room_join=True,
            room=room,
            # The student speaks and listens. They have no business publishing
            # data or video into the room.
            can_publish=True,
            can_subscribe=True,
            can_publish_data=False,
        ))
        .with_room_config(api.RoomConfiguration(
            agents=[api.RoomAgentDispatch(
                agent_name=settings.livekit_agent_name,
                metadata=metadata,
            )],
        ))
        .to_jwt()
    )

    return VoiceToken(url=settings.livekit_url, token=token, room=room,
                      keyterms=[str(k) for k in keyterms][:100])
