"""
ExamSaver — the clinical case voice worker.

Runs as its own process, registers with LiveKit Cloud, and is dispatched by name
into rooms minted by `/api/v1/voice/token`:

    student's mic → Deepgram nova-3-medical → OUR ENGINE → Deepgram Aura → student

The middle box is the whole point, and it is why this is not medkit's worker
with the names changed. A vanilla agent hands the persona to an LLM and lets it
answer. Ours cannot: every utterance has to be matched against the case's cues,
credited to the rubric, answered from authored text where possible, and leak-
checked where not. So `llm_node` is overridden and the "LLM" is
`case_engine.turns.take_turn` — the same function the HTTP endpoint calls, so
the two can never drift on something that decides marks.

Run:
    ./.venv-voice/bin/python voice_agent.py dev

Two processes are needed for voice to work: this one and the FastAPI server that
mints tokens. This worker holds no case knowledge — it reads a session id out of
room metadata and loads everything itself.
"""
from __future__ import annotations

import asyncio
import json
import logging
import os
import sys
from pathlib import Path
from typing import Any, AsyncIterable, Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))

from livekit import agents
from livekit.agents import Agent, AgentSession, RoomInputOptions, WorkerOptions, cli
from livekit.agents import llm as lk_llm
from livekit.plugins import deepgram, silero

from app.core.config import settings
from app.services.ai_generator import generator
from app.services.case_engine import turns
from app.services.case_engine.library import BlueprintUnusableError, load_revision

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("examsaver.voice")

# What the patient says when the engine cannot answer at all. Authored, because
# the one moment you least want improvisation is the moment something broke.
FALLBACK_LINE = "Sorry doctor, I did not hear you well."


def _supabase():
    """A fresh service-role client, as everywhere else in this codebase."""
    from supabase import create_client
    return create_client(settings.supabase_url, settings.supabase_service_role_key)


class ClerkingAgent(Agent):
    """A patient whose every word comes from a reviewed case.

    Holds the session state in memory for the life of the room and writes
    through to Postgres after each turn. The in-memory copy is the working set;
    the database is the record the mark is computed from.
    """

    def __init__(self, session_id: str, user_id: str) -> None:
        super().__init__(instructions="")  # the persona lives in the blueprint
        self.session_id = session_id
        self.user_id = user_id
        self.sb = _supabase()
        self.row: dict[str, Any] = {}
        self.loaded = None
        self._lock = asyncio.Lock()

    # ── Loading ───────────────────────────────────────────────────────────

    def load(self) -> None:
        res = (self.sb.table("clinical_case_sessions").select("*")
               .eq("id", self.session_id).limit(1).execute())
        if not res.data:
            raise RuntimeError(f"no such session {self.session_id}")
        self.row = res.data[0]
        if self.row["user_id"] != self.user_id:
            raise RuntimeError("session does not belong to the token holder")

        case = (self.sb.table("clinical_cases").select("id, slug, title, department")
                .eq("id", self.row["case_id"]).limit(1).execute()).data[0]
        rev = (self.sb.table("clinical_case_revisions").select("id, blueprint")
               .eq("id", self.row["revision_id"]).limit(1).execute()).data[0]

        self.loaded = load_revision(
            self.row["revision_id"], case_id=case["id"], slug=case["slug"],
            title=case["title"], department=case["department"],
            blueprint=rev["blueprint"],
        )

    # ── The engine, in place of an LLM ────────────────────────────────────

    async def llm_node(
        self,
        chat_ctx: lk_llm.ChatContext,
        tools: list,
        model_settings: Any,
    ) -> AsyncIterable[str]:
        """Answer one thing the student said.

        Yields a plain string, which the node contract allows — there is no LLM
        call here at all on the common path, because a single matched fact is
        answered from authored text.

        Serialised on a lock: LiveKit can deliver a second utterance while the
        first is still being scored, and two concurrent turns would interleave
        their writes to the coverage map.
        """
        utterance = _last_user_text(chat_ctx)
        if not utterance:
            yield FALLBACK_LINE
            return

        async with self._lock:
            try:
                text = await self._turn(utterance)
            except Exception:
                logger.exception("turn failed for session %s", self.session_id)
                text = FALLBACK_LINE

        yield text

    async def _turn(self, utterance: str) -> str:
        phase = self.row.get("phase") or "biodata"

        if turns.breaker_tripped(self.row.get("turn_count") or 0):
            nxt = turns.next_phase_after_breaker(phase)
            self.row["phase"] = nxt
            await asyncio.to_thread(
                lambda: self.sb.table("clinical_case_sessions")
                .update({"phase": nxt}).eq("id", self.session_id).execute())
            return turns.BREAKER_LINE

        matched = dict(self.row.get("matched_rubric") or {})
        penalties = list(self.row.get("penalties") or [])

        outcome = await turns.take_turn(
            utterance, self.loaded, phase, matched, penalties,
            chat=generator._chat,
            patient_model_chain=settings.case_patient_model_chain,
            classifier_model_chain=settings.case_classifier_model_chain,
            user_id=self.user_id,
            llm_calls_used=self.row.get("llm_call_count") or 0,
        )

        self.row["matched_rubric"] = outcome.matched_rubric
        self.row["penalties"] = outcome.penalties
        self.row["turn_count"] = (self.row.get("turn_count") or 0) + 1
        if outcome.leaked:
            self.row["leak_rejections"] = (self.row.get("leak_rejections") or 0) + 1

        # Written off the event loop so a slow round trip does not stall the
        # audio pipeline. Credit is committed before the reply is spoken, which
        # is the same ordering the HTTP path uses and for the same reason.
        await asyncio.to_thread(self._persist, utterance, outcome, phase)
        return outcome.reply.text

    def _persist(self, utterance: str, outcome: turns.TurnOutcome, phase: str) -> None:
        self.sb.table("clinical_case_sessions").update({
            "matched_rubric": outcome.matched_rubric,
            "penalties": outcome.penalties,
            "turn_count": self.row["turn_count"],
            "leak_rejections": self.row.get("leak_rejections") or 0,
            "last_turn_at": "now()",
        }).eq("id", self.session_id).execute()

        self.sb.table("clinical_case_turns").insert([
            {"session_id": self.session_id, "role": "student", "phase": phase,
             "content": utterance,
             "matched_rubric_ids": [m["rubric_id"] for m in outcome.matched
                                    if m["rubric_id"]],
             "match_source": outcome.match_source},
            # Spelled out for the same reason as the HTTP route: PostgREST
            # fills a key this row omits with an explicit NULL, which beats the
            # column DEFAULT and violates NOT NULL.
            {"session_id": self.session_id, "role": outcome.reply.who, "phase": phase,
             "content": outcome.reply.text, "render_source": outcome.reply.source,
             "matched_rubric_ids": []},
        ]).execute()


def _last_user_text(chat_ctx: lk_llm.ChatContext) -> str:
    """The most recent thing the student said, as text."""
    for item in reversed(list(getattr(chat_ctx, "items", []) or [])):
        if getattr(item, "role", None) != "user":
            continue
        content = getattr(item, "content", None)
        if isinstance(content, str):
            return content.strip()
        if isinstance(content, list):
            parts = [c for c in content if isinstance(c, str)]
            if parts:
                return " ".join(parts).strip()
    return ""


def _metadata(ctx: agents.JobContext) -> dict:
    """Dispatch metadata first, room metadata as a fallback."""
    for raw in (getattr(ctx.job, "metadata", None), ctx.room.metadata):
        if raw:
            try:
                return json.loads(raw)
            except json.JSONDecodeError:
                logger.warning("metadata is not JSON: %r", str(raw)[:120])
    return {}


async def entrypoint(ctx: agents.JobContext) -> None:
    await ctx.connect()

    meta = _metadata(ctx)
    session_id = meta.get("session_id")
    user_id = meta.get("user_id")
    keyterms = [str(k) for k in (meta.get("keyterms") or [])][:100]

    if not session_id or not user_id:
        logger.error("room %s has no session in its metadata; leaving", ctx.room.name)
        return

    agent = ClerkingAgent(session_id, user_id)
    try:
        await asyncio.to_thread(agent.load)
    except BlueprintUnusableError:
        logger.exception("revision fails validation; refusing the room")
        return
    except Exception:
        logger.exception("could not load session %s", session_id)
        return

    voice = (settings.case_tts_model_male
             if _patient_is_male(agent.loaded.blueprint)
             else settings.case_tts_model)

    logger.info(
        "room=%s session=%s case=%s keyterms=%d voice=%s",
        ctx.room.name, session_id, agent.loaded.slug, len(keyterms), voice,
    )

    session = AgentSession(
        # Keyterms are the single highest-value knob we have: a word the
        # recogniser mangles is a mark lost for a question the student actually
        # asked, and the blueprint already enumerates the at-risk vocabulary.
        stt=deepgram.STT(
            model=settings.case_stt_model,
            language="en",
            keyterm=keyterms or None,
            punctuate=True,
            filler_words=False,
        ),
        tts=deepgram.TTS(model=voice),
        vad=silero.VAD.load(),
        # No `llm=`: ClerkingAgent.llm_node replaces it entirely.
    )

    await session.start(agent=agent, room=ctx.room,
                        room_input_options=RoomInputOptions())

    # The scene-setting line is verbatim and model-free, so it is spoken
    # directly rather than generated.
    await session.say(agent.loaded.opening(), allow_interruptions=True)


def _patient_is_male(blueprint: dict) -> bool:
    sex = (((blueprint.get("patient") or {}).get("biodata") or {})
           .get("sex") or {}).get("patient_says") or ""
    return "man" in sex.lower() or "male" in sex.lower()


if __name__ == "__main__":
    if not (settings.livekit_url and settings.livekit_api_key
            and settings.livekit_api_secret):
        raise SystemExit(
            "LiveKit is not configured. Set LIVEKIT_URL, LIVEKIT_API_KEY and "
            "LIVEKIT_API_SECRET in backend/.env.local — see backend/.env.example."
        )

    # Passed explicitly rather than left to the environment. livekit-agents
    # reads LIVEKIT_* from real environment variables, but ours live in
    # backend/.env.local and reach us through pydantic-settings, which the
    # LiveKit CLI knows nothing about — so the worker would start, find no
    # ws_url, and die. Passing them here also keeps ONE source of truth: the
    # worker and the token endpoint read the same config object, and cannot
    # drift onto different LiveKit projects.
    #
    # Dispatched explicitly by name, so the worker never wanders into a room
    # that is not a case session.
    cli.run_app(WorkerOptions(
        entrypoint_fnc=entrypoint,
        agent_name=settings.livekit_agent_name,
        ws_url=settings.livekit_url,
        api_key=settings.livekit_api_key,
        api_secret=settings.livekit_api_secret,
    ))
