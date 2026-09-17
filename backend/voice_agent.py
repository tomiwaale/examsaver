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
import re
import json
import logging
import os
import sys
from pathlib import Path
from typing import Any, AsyncIterable, Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))

from livekit import agents
from livekit.agents import Agent, AgentSession, RoomInputOptions, WorkerOptions, cli
from livekit.agents.voice.turn import InterruptionOptions
from livekit.agents import llm as lk_llm
from livekit.plugins import deepgram, silero

from app.core.config import settings
from app.services.ai_generator import generator
from app.services.case_engine import viva_flow
from app.services.case_engine import turns
from app.services.case_engine.library import BlueprintUnusableError, load_revision

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("examsaver.voice")

# What the patient says when the engine cannot answer at all. Authored, because
# the one moment you least want improvisation is the moment something broke.
FALLBACK_LINE = "Sorry doctor, I did not hear you well."


from supabase import acreate_client


def _supabase():
    """A fresh service-role client, as everywhere else in this codebase."""
    from supabase import create_client
    return create_client(settings.supabase_url, settings.supabase_service_role_key)


class _UnusedLLM(lk_llm.LLM):
    """Present so the pipeline reaches `llm_node`; never invoked.

    `ClerkingAgent.llm_node` is overridden and returns authored text without
    delegating, so `chat()` is unreachable. It raises rather than returning
    empty, because a silent empty reply here would look exactly like the bug
    this class exists to prevent.
    """

    def chat(self, *, chat_ctx, tools=None, **kwargs):  # noqa: ANN001, ANN003
        raise RuntimeError(
            "_UnusedLLM.chat was called; ClerkingAgent.llm_node should have "
            "answered this turn. A patient must never be voiced by a model."
        )


# Said when a turn fails. Deliberately not an apology for a technical fault:
# the student is in an examination and should be told to carry on, not handed a
# reason to believe their answer was lost.
CONSULTANT_FALLBACK_LINE = "Go on."


class ConsultantAgent(Agent):
    """The examiner: takes the presentation, then asks the planned questions.

    Every decision about WHAT is asked, what is recorded and when the viva ends
    belongs to `viva_flow`, which the HTTP route calls too. This class owns only
    the microphone end of it — otherwise a spoken viva and a typed one would
    slowly become two different examinations, and the mark is computed from what
    viva_flow writes.

    The session row is re-read before every turn rather than held in memory.
    `viva_index` moves underneath us on each question, and a stale copy would
    ask question three twice and never ask question four.
    """

    def __init__(self, session_id: str, user_id: str) -> None:
        super().__init__(instructions="")  # the consultant's world is built by viva_flow
        self.session_id = session_id
        self.user_id = user_id
        self.sb = _supabase()          # sync, for the blocking load below
        self._asb = None               # async, because viva_flow awaits its client
        self.row: dict[str, Any] = {}
        self.loaded = None
        self._lock = asyncio.Lock()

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

    def opening_line(self) -> str:
        """What the consultant says on joining.

        A student who drops out mid-viva and dials back in is asked the question
        they were on, not invited to present a second time — the plan and the
        index already survived in the session row, and re-presenting would write
        a second summary over the judged one.
        """
        if (self.row.get("phase") or "") != "viva":
            return viva_flow.PRESENTATION_PROMPT
        rows = self.row.get("viva_plan") or []
        index = int(self.row.get("viva_index") or 0)
        if 0 <= index < len(rows):
            asked = (rows[index] or {}).get("question") or ""
            if asked:
                return f"Let us continue. {asked}"
        return viva_flow.PRESENTATION_PROMPT

    async def _client(self):
        if self._asb is None:
            self._asb = await acreate_client(
                settings.supabase_url, settings.supabase_service_role_key)
        return self._asb

    async def llm_node(
        self,
        chat_ctx: lk_llm.ChatContext,
        tools: list,
        model_settings: Any,
    ) -> AsyncIterable[str]:
        """One spoken turn: the presentation, or an answer to the current question."""
        utterance = _last_user_text(chat_ctx)
        if not utterance:
            yield CONSULTANT_FALLBACK_LINE
            return

        async with self._lock:
            try:
                text = await self._turn(utterance)
            except Exception:
                logger.exception("viva turn failed for session %s", self.session_id)
                text = CONSULTANT_FALLBACK_LINE

        yield text

    async def _turn(self, utterance: str) -> str:
        sb = await self._client()
        res = await (sb.table("clinical_case_sessions").select("*")
                     .eq("id", self.session_id).limit(1).execute())
        if not res.data:
            return CONSULTANT_FALLBACK_LINE
        self.row = res.data[0]

        if self.row.get("status") != "active" or (self.row.get("phase") or "") == "report":
            return "Thank you. That is all."

        common = dict(user_id=self.user_id, client_turn_id=None,
                      chat=generator._chat,
                      model_chain=settings.case_consultant_model_chain)

        if (self.row.get("phase") or "") != "viva":
            turn = await viva_flow.present(sb, self.row, self.loaded, utterance, **common)
        else:
            turn = await viva_flow.answer(sb, self.row, self.loaded, utterance, **common)

        return turn.consultant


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

        # "Let's move on." The in-memory row moves with it, because the next
        # utterance is matched against this phase and a stale copy would keep
        # the student in a section they have left.
        if outcome.advanced_to:
            self.row["phase"] = outcome.advanced_to

        # Written off the event loop so a slow round trip does not stall the
        # audio pipeline. Credit is committed before the reply is spoken, which
        # is the same ordering the HTTP path uses and for the same reason.
        await asyncio.to_thread(self._persist, utterance, outcome, phase)
        return outcome.reply.text

    def _persist(self, utterance: str, outcome: turns.TurnOutcome, phase: str) -> None:
        # `phase` is where the turn STARTED. The student's own words belong to
        # the section they were in; only the reply belongs to the new one.
        new_phase = outcome.advanced_to or phase

        self.sb.table("clinical_case_sessions").update({
            "matched_rubric": outcome.matched_rubric,
            "penalties": outcome.penalties,
            "turn_count": self.row["turn_count"],
            "leak_rejections": self.row.get("leak_rejections") or 0,
            "phase": new_phase,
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
            {"session_id": self.session_id, "role": outcome.reply.who, "phase": new_phase,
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

    # Which examination this room is: the patient being clerked, or the
    # consultant taking the presentation and viva. The token endpoint puts the
    # act in the room metadata, and the rooms are named apart so each gets its
    # own dispatch.
    act = (meta.get("act") or "clerk").lower()
    agent = (ConsultantAgent(session_id, user_id) if act == "viva"
             else ClerkingAgent(session_id, user_id))
    try:
        await asyncio.to_thread(agent.load)
    except BlueprintUnusableError:
        logger.exception("revision fails validation; refusing the room")
        return
    except Exception:
        logger.exception("could not load session %s", session_id)
        return

    voice = (settings.case_tts_model_consultant if act == "viva"
             else settings.case_tts_model_male
             if _patient_is_male(agent.loaded.blueprint)
             else settings.case_tts_model)

    logger.info(
        "room=%s session=%s act=%s case=%s keyterms=%d voice=%s",
        ctx.room.name, session_id, act, agent.loaded.slug, len(keyterms), voice,
    )

    # The consultant is not interruptible; the patient is. Talking over a
    # patient is how clerking actually goes, and the engine scores the
    # student's question either way. Talking over an EXAMINER means answering a
    # question you have not finished hearing, and the viva marks that answer.
    turn_handling = ({"turn_handling": {"interruption": InterruptionOptions(enabled=False)}}
                     if act == "viva" else {})

    session = AgentSession(
        **turn_handling,
        # Keyterms are the single highest-value knob we have: a word the
        # recogniser mangles is a mark lost for a question the student actually
        # asked, and the blueprint already enumerates the at-risk vocabulary.
        # `api_key` is passed explicitly for the same reason the LiveKit
        # credentials are (see __main__ below): the plugin reads
        # DEEPGRAM_API_KEY from the real environment, and ours lives in
        # backend/.env and reaches us through pydantic-settings, which the
        # plugin knows nothing about. Without this the worker accepts the job,
        # joins the room, loads the case — and only then dies building the
        # session, which looks like a LiveKit fault and is not one.
        stt=deepgram.STT(
            model=settings.case_stt_model,
            api_key=settings.deepgram_api_key,
            language="en",
            keyterm=keyterms or None,
            punctuate=True,
            filler_words=False,
        ),
        tts=deepgram.TTS(model=voice, api_key=settings.deepgram_api_key),
        vad=silero.VAD.load(),
        # `llm=` is a STAND-IN and is never called. ClerkingAgent.llm_node
        # answers every turn from authored text, so the session genuinely has
        # no model — but livekit-agents >=1.6 returns early when `llm is None`
        # (agent_activity: "skip response if no llm is set") and llm_node is
        # then never reached. On 1.5 the same code answered normally.
        #
        # The failure is silent, which is what makes it worth a comment: STT
        # transcribes, the user turn completes, and the pipeline simply stops.
        # No reply, no row, no error in the log — a call that looks connected
        # and answers nothing.
        llm=_UnusedLLM(),
    )

    await session.start(agent=agent, room=ctx.room,
                        room_input_options=RoomInputOptions())

    if act == "viva":
        # The consultant is heard out. A student who talks over the question is
        # answering one they have not finished hearing, and the engine would
        # mark them on it.
        await session.say(agent.opening_line(), allow_interruptions=False)
    else:
        # The scene-setting line is verbatim and model-free, so it is spoken
        # directly rather than generated.
        await session.say(agent.loaded.opening(), allow_interruptions=True)


def _patient_is_male(blueprint: dict) -> bool:
    """Which Aura voice reads the patient's lines.

    Female is tested FIRST and on whole words, because the obvious substring
    test is wrong in both directions: "woman" contains "man" and "female"
    contains "male", so `"man" in sex` matched every patient and read every
    woman in a man's voice. Amina Bello introducing herself as "I am a woman"
    and answering in aura-orion is how this was found.

    Anything unrecognised falls to the female default rather than guessing,
    which is a voice, not a diagnosis — and is the caller's default already.
    """
    sex = (((blueprint.get("patient") or {}).get("biodata") or {})
           .get("sex") or {}).get("patient_says") or ""
    words = set(re.findall(r"[a-z]+", sex.lower()))
    if words & {"woman", "female", "girl", "lady", "she", "her"}:
        return False
    return bool(words & {"man", "male", "boy", "gentleman", "he", "him"})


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
