"""
Clinical case scenarios — catalogue, session start, resume.

A student clerks a virtual patient by voice and is marked on what they actually
asked. Two rules shape every handler here:

  THE SERVER OWNS THE TRANSCRIPT. Unlike `chat.py`, where the client sends its
  history back with each request, nothing a client says about what happened is
  trusted. The request carries one utterance and an idempotency key; the turn,
  the matched rubric ids and the score are written here. A client that supplies
  its own transcript can claim to have asked anything.

  THE COVERAGE MAP IS WITHHELD WHILE THE SESSION IS LIVE. It is the answer key
  in progress: knowing you have not been credited for "asked about the scrotum"
  tells you to go and examine the scrotum. It is released with the report.

Quota is charged exactly once, in `start`. No other endpoint checks it — a 402
forty minutes into a clerking would destroy forty minutes of work. Runtime cost
is bounded by the circuit breakers on the session row instead.
"""
from __future__ import annotations

import dataclasses
import logging
import uuid
from typing import Any, Literal, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from supabase import acreate_client

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services.ai_generator import generator
from app.services.case_engine import classifier, patient
from app.services.case_engine.library import BlueprintUnusableError, LoadedCase, load_revision
from app.services.plan_enforcement import (
    enforce_clinical_case_quota,
    get_plan_limits,
)

logger = logging.getLogger(__name__)
router = APIRouter()

# Circuit breakers, not meters. Hitting one advances the phase rather than
# raising: the cost stops climbing and the student still gets marked on what
# they did. See migration 108.
MAX_TURNS_PER_SESSION = 120
MAX_LLM_CALLS_PER_SESSION = 90

CLERKING_PHASES = (
    "biodata", "presenting_complaint", "hpc", "systemic_review", "past_history",
    "drug_history", "family_history", "social_history", "summary", "examination",
    "differential", "investigations", "management", "presentation", "viva", "report",
)


# ── Models ────────────────────────────────────────────────────────────────────


class CaseCard(BaseModel):
    id: str
    slug: str
    title: str
    department: str
    exam_target: str
    difficulty: str
    rubric_items: int = 0


class StartRequest(BaseModel):
    # Client-generated, so a retry over hospital wifi resumes the session it
    # already paid for instead of minting a second one.
    client_session_id: str = Field(min_length=8, max_length=64)


class TurnRequest(BaseModel):
    utterance: str = Field(min_length=1, max_length=1000)
    # Idempotent retry of one turn over flaky wifi.
    client_turn_id: Optional[str] = Field(default=None, max_length=64)
    # Narrow matching to the current phase. Off by default: a student may
    # legitimately go back to the history while examining.
    scope_to_phase: bool = False


class TurnResponse(BaseModel):
    reply: dict[str, Any]
    matched: list[dict[str, Any]] = []
    phase: str
    turn_count: int
    advanced: bool = False
    # Deliberately absent: the coverage map and the score. Both are the answer
    # key while the session is live.


class SessionState(BaseModel):
    session_id: str
    case_id: str
    slug: str
    title: str
    department: str
    phase: str
    status: str
    opening: str
    turns: list[dict[str, Any]] = []
    turn_count: int = 0
    resumed: bool = False
    # Everything the recogniser needs, derived from the case and fixed for the
    # life of the revision.
    asr_keyterms: list[str] = []
    # Deliberately absent: matched_rubric, score, blueprint.


# ── Helpers ───────────────────────────────────────────────────────────────────


async def _client():
    return await acreate_client(settings.supabase_url, settings.supabase_service_role_key)


async def _load_published_case(sb, case_id: str) -> tuple[dict, dict]:
    """The case and its live revision, or the right HTTP error.

    Handlers run under the service role, so RLS is bypassed and `status` must be
    checked here. A draft is unreviewed medical content; a student must never
    reach one.
    """
    res = await sb.table("clinical_cases").select(
        "id, slug, title, department, status, live_revision_id"
    ).eq("id", case_id).limit(1).execute()
    rows = res.data or []
    if not rows:
        raise HTTPException(status_code=404, detail="Case not found.")
    case = rows[0]

    if case["status"] != "published" or not case.get("live_revision_id"):
        # 404 rather than 403: the existence of an unpublished case is not the
        # student's business.
        raise HTTPException(status_code=404, detail="Case not found.")

    rev = await sb.table("clinical_case_revisions").select(
        "id, blueprint"
    ).eq("id", case["live_revision_id"]).limit(1).execute()
    rev_rows = rev.data or []
    if not rev_rows:
        logger.error("case %s points at a missing revision %s",
                     case_id, case["live_revision_id"])
        raise HTTPException(status_code=409, detail="This case is being updated.")
    return case, rev_rows[0]


async def _owned_session(sb, session_id: str, user_id: str) -> dict:
    res = await sb.table("clinical_case_sessions").select("*").eq(
        "id", session_id).limit(1).execute()
    rows = res.data or []
    if not rows:
        raise HTTPException(status_code=404, detail="Session not found.")
    if rows[0]["user_id"] != user_id:
        # Same reasoning as above: do not confirm that someone else's session
        # exists.
        raise HTTPException(status_code=404, detail="Session not found.")
    return rows[0]


async def _turns(sb, session_id: str) -> list[dict]:
    """Ordered by id, not created_at.

    Both halves of an exchange are inserted in one statement and share a
    timestamp, so only the serial orders them — the same reasoning as
    `chat.get_chat_history`.
    """
    res = await sb.table("clinical_case_turns").select(
        "id, role, phase, content, render_source, match_source, disputed, created_at"
    ).eq("session_id", session_id).order("id").limit(400).execute()
    return res.data or []


def _state(case: dict, loaded, session: dict, turns: list[dict], resumed: bool) -> SessionState:
    return SessionState(
        session_id=session["id"],
        case_id=case["id"],
        slug=case["slug"],
        title=case["title"],
        department=case["department"],
        phase=session["phase"],
        status=session["status"],
        opening=loaded.opening(),
        turns=turns,
        turn_count=session.get("turn_count", 0),
        resumed=resumed,
        asr_keyterms=list(loaded.keyterms),
    )


# ── Routes ────────────────────────────────────────────────────────────────────


@router.get("/", response_model=list[CaseCard])
async def list_cases(
    department: Optional[Literal["medicine", "surgery"]] = None,
    current_user: AuthUser = Depends(get_current_user),
):
    """The published catalogue.

    Reads the `clinical_case_cards` view, which excludes `blueprint` — that
    column holds the diagnosis and the marking scheme, and no list endpoint has
    any business selecting it.
    """
    sb = await _client()
    q = sb.table("clinical_case_cards").select(
        "id, slug, title, department, exam_target, difficulty, rubric_items"
    )
    if department:
        q = q.eq("department", department)
    res = await q.order("published_at", desc=True).limit(100).execute()
    return [CaseCard(**row) for row in (res.data or [])]


@router.post("/{case_id}/start", response_model=SessionState)
async def start_session(
    case_id: str,
    req: StartRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """Begin clerking, or return the session this client already started.

    Ordering matters and is deliberate:

      1. resolve the case and pin its revision
      2. re-validate the blueprint      -> 409, no quota charged
      3. idempotent replay              -> return the existing session, no charge
      4. quota                          -> 402
      5. charge, then insert

    Validation before quota so a broken case never costs a student their monthly
    allowance. Replay before quota so a retry never charges twice.
    """
    sb = await _client()
    case, revision = await _load_published_case(sb, case_id)

    try:
        loaded = load_revision(
            revision["id"], case_id=case["id"], slug=case["slug"], title=case["title"],
            department=case["department"], blueprint=revision["blueprint"],
        )
    except BlueprintUnusableError:
        # Logged with the failing rules inside load_revision.
        raise HTTPException(
            status_code=409,
            detail="This case is being reviewed and is temporarily unavailable.",
        )

    existing = await sb.table("clinical_case_sessions").select("*").eq(
        "user_id", current_user.id).eq(
        "client_session_id", req.client_session_id).limit(1).execute()
    if existing.data:
        session = existing.data[0]
        return _state(case, loaded, session, await _turns(sb, session["id"]), resumed=True)

    limits = await get_plan_limits(current_user.id, sb)
    enforce_clinical_case_quota(limits)

    # The RPC re-checks the cap inside the same statement that increments it, so
    # two starts racing cannot both pass the Python gate above and both win.
    cap = limits.clinical_cases_per_month
    charged = await sb.rpc(
        "increment_clinical_case_count",
        {"p_user_id": current_user.id, "p_cap": None if cap == -1 else cap},
    ).execute()
    if charged.data == -1:
        # Lost the race. Re-raise through the same helper so the client gets the
        # identical 402 body — reason, message and required_plan — that the
        # Python gate above would have produced.
        enforce_clinical_case_quota(
            dataclasses.replace(limits, clinical_cases_used=max(cap, 0))
        )

    session_id = str(uuid.uuid4())
    try:
        inserted = await sb.table("clinical_case_sessions").insert({
            "id": session_id,
            "user_id": current_user.id,
            "case_id": case["id"],
            "revision_id": revision["id"],
            "client_session_id": req.client_session_id,
            "phase": "biodata",
            "status": "active",
        }).execute()
        session = inserted.data[0]
    except Exception:
        # The unit is given back rather than eaten by a failure the student had
        # no part in. A Free user has one case a month.
        logger.exception("failed to create clinical case session for %s", current_user.id)
        try:
            await sb.rpc("refund_clinical_case_count",
                         {"p_user_id": current_user.id}).execute()
        except Exception:
            logger.exception("refund failed for %s after a failed session insert",
                             current_user.id)
        raise HTTPException(status_code=503, detail="Could not start the session.")

    # The scene-setting line is verbatim and model-free, so it is a real turn
    # from the first moment and the transcript is never empty.
    await sb.table("clinical_case_turns").insert({
        "session_id": session_id,
        "role": "system",
        "phase": "biodata",
        "content": loaded.opening(),
        "render_source": "verbatim",
    }).execute()

    return _state(case, loaded, session, await _turns(sb, session_id), resumed=False)


@router.post("/sessions/{session_id}/turn", response_model=TurnResponse)
async def take_turn(
    session_id: str,
    req: TurnRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """One thing the student said, and the patient's answer.

    The order is the containment, and it has one rule: THE SCORING-RELEVANT
    WRITE HAPPENS BEFORE THE MODEL CALL. The utterance is matched and the
    coverage map updated and committed first; only then is a reply rendered. So
    a model that fails, or a connection that drops, loses prose and never
    credit.
    """
    sb = await _client()
    session = await _owned_session(sb, session_id, current_user.id)
    if session["status"] != "active":
        raise HTTPException(status_code=409, detail="This session is already finished.")

    if req.client_turn_id:
        prior = await sb.table("clinical_case_turns").select("*").eq(
            "session_id", session_id).eq(
            "client_turn_id", req.client_turn_id).limit(1).execute()
        if prior.data:
            # Replay. Return what was persisted rather than regenerating: a
            # retried turn must not be a second chance at a different answer.
            return await _replay(sb, session, prior.data[0])

    loaded = await _loaded_for(sb, session)
    phase = session["phase"]

    # Circuit breaker. Not a 402 — the phase advances with a fixed line, which
    # is both a cost ceiling and realistic exam pressure.
    if session["turn_count"] >= MAX_TURNS_PER_SESSION:
        return await _force_advance(sb, session, loaded)

    hits = loaded.matcher.match(
        req.utterance, phases=[phase] if req.scope_to_phase else None)

    used_classifier = False
    if not hits:
        # The constrained fallback, and only when cues missed. It returns rubric
        # ids rather than content ids, so its results credit the mark but cannot
        # make the patient say anything.
        found = await classifier.classify(
            req.utterance, loaded.rubric, phase,
            chat=generator._chat,
            model_chain=settings.case_classifier_model_chain,
            user_id=current_user.id, case_id=loaded.case_id,
        )
        used_classifier = bool(found)
        for hit in found:
            _credit(session, hit.item_id, hit.confidence, req.utterance, loaded)

    matched_out = []
    for hit in hits:
        rid = loaded.rubric_id_for(hit.content_id)
        if rid:
            _credit(session, rid, hit.confidence, req.utterance, loaded)
        matched_out.append({
            "content_id": hit.content_id, "rubric_id": rid,
            "tier": hit.tier, "confidence": round(hit.confidence, 3),
        })

    # Commit the credit BEFORE the reply is generated.
    await sb.table("clinical_case_sessions").update({
        "matched_rubric": session["matched_rubric"],
        "penalties": session["penalties"],
        "turn_count": session["turn_count"] + 1,
        "last_turn_at": "now()",
    }).eq("id", session_id).execute()

    reply = await patient.render(
        req.utterance, hits, loaded.content, loaded.persona, loaded.lexicon(phase),
        chat=generator._chat,
        model_chain=settings.case_patient_model_chain,
        user_id=current_user.id, case_id=loaded.case_id,
        allow_model=session["llm_call_count"] < MAX_LLM_CALLS_PER_SESSION,
    )

    await sb.table("clinical_case_turns").insert([
        {"session_id": session_id, "role": "student", "phase": phase,
         "content": req.utterance, "client_turn_id": req.client_turn_id,
         "matched_rubric_ids": [m["rubric_id"] for m in matched_out if m["rubric_id"]],
         "match_source": "classifier" if used_classifier else ("cue" if hits else "none")},
        {"session_id": session_id, "role": reply.who, "phase": phase,
         "content": reply.text, "render_source": reply.source},
    ]).execute()

    if reply.leaked:
        # A published case whose turns are being rejected is a prompt bug, and
        # this counter is how it gets noticed.
        await sb.table("clinical_case_sessions").update({
            "leak_rejections": session.get("leak_rejections", 0) + 1,
        }).eq("id", session_id).execute()

    return TurnResponse(
        reply=reply.as_dict(), matched=matched_out, phase=phase,
        turn_count=session["turn_count"] + 1,
    )


def _credit(session: dict, rubric_id: str, confidence: float,
            utterance: str, loaded: "LoadedCase") -> None:
    """Record coverage, or a penalty. Additive across the session: a miss on
    turn four is recoverable on turn twenty."""
    kind = loaded.rubric.kind(rubric_id)
    if kind in ("harmful", "wasteful"):
        if not any(p.get("rubric_id") == rubric_id for p in session["penalties"]):
            session["penalties"].append({"rubric_id": rubric_id,
                                         "reason": "requested during the session"})
        return
    prior = (session["matched_rubric"] or {}).get(rubric_id) or {}
    if confidence > float(prior.get("confidence") or 0):
        session["matched_rubric"][rubric_id] = {
            "confidence": round(confidence, 3), "evidence": utterance[:300],
        }


async def _loaded_for(sb, session: dict) -> "LoadedCase":
    """The session's OWN pinned revision, never the case's current one."""
    case = await sb.table("clinical_cases").select(
        "id, slug, title, department").eq("id", session["case_id"]).limit(1).execute()
    rev = await sb.table("clinical_case_revisions").select("id, blueprint").eq(
        "id", session["revision_id"]).limit(1).execute()
    if not case.data or not rev.data:
        raise HTTPException(status_code=409, detail="This case is being updated.")
    row = case.data[0]
    try:
        return load_revision(
            session["revision_id"], case_id=row["id"], slug=row["slug"],
            title=row["title"], department=row["department"],
            blueprint=rev.data[0]["blueprint"])
    except BlueprintUnusableError:
        raise HTTPException(
            status_code=409,
            detail="This case is being reviewed and is temporarily unavailable.")


async def _replay(sb, session: dict, student_turn: dict) -> TurnResponse:
    """Return the turn that was already persisted under this client_turn_id."""
    later = await sb.table("clinical_case_turns").select("*").eq(
        "session_id", session["id"]).gt("id", student_turn["id"]).order("id").limit(1).execute()
    reply = later.data[0] if later.data else None
    return TurnResponse(
        reply={"text": reply["content"] if reply else "",
               "source": (reply or {}).get("render_source") or "verbatim",
               "who": (reply or {}).get("role") or "patient",
               "leaked": False, "leak_kinds": []},
        matched=[{"rubric_id": r} for r in (student_turn.get("matched_rubric_ids") or [])],
        phase=student_turn["phase"], turn_count=session["turn_count"],
    )


async def _force_advance(sb, session: dict, loaded: "LoadedCase") -> TurnResponse:
    """The circuit breaker fired. Move on rather than refuse."""
    nudge = ("The consultant is waiting. Wrap up what you have and present "
             "the case.")
    nxt = "presentation" if session["phase"] != "presentation" else "viva"
    await sb.table("clinical_case_sessions").update(
        {"phase": nxt, "last_turn_at": "now()"}).eq("id", session["id"]).execute()
    await sb.table("clinical_case_turns").insert({
        "session_id": session["id"], "role": "system", "phase": nxt,
        "content": nudge, "render_source": "verbatim"}).execute()
    return TurnResponse(
        reply={"text": nudge, "source": "verbatim", "who": "examiner",
               "leaked": False, "leak_kinds": []},
        matched=[], phase=nxt, turn_count=session["turn_count"], advanced=True)


@router.get("/sessions/{session_id}", response_model=SessionState)
async def resume_session(
    session_id: str,
    current_user: AuthUser = Depends(get_current_user),
):
    """Rehydrate a session completely.

    Resume is the ordinary case, not the exception — students clerk on hospital
    wifi between ward rounds. Everything needed to carry on is server-side, so
    this returns the whole state and the client holds none of it.
    """
    sb = await _client()
    session = await _owned_session(sb, session_id, current_user.id)
    case, revision = await _load_published_case(sb, session["case_id"])

    # The session's OWN revision, not the case's current one: republishing must
    # not move the mark scheme under a student who is halfway through.
    rev = await sb.table("clinical_case_revisions").select("id, blueprint").eq(
        "id", session["revision_id"]).limit(1).execute()
    if not rev.data:
        raise HTTPException(status_code=409, detail="This case is being updated.")

    try:
        loaded = load_revision(
            session["revision_id"], case_id=case["id"], slug=case["slug"],
            title=case["title"], department=case["department"],
            blueprint=rev.data[0]["blueprint"],
        )
    except BlueprintUnusableError:
        raise HTTPException(
            status_code=409,
            detail="This case is being reviewed and is temporarily unavailable.",
        )

    return _state(case, loaded, session, await _turns(sb, session_id), resumed=True)


@router.get("/sessions", response_model=list[dict])
async def my_sessions(current_user: AuthUser = Depends(get_current_user)):
    """Recent sessions, newest first — the resume card and the history list.

    `matched_rubric` is not selected: it is the answer key for any session still
    running.
    """
    sb = await _client()
    res = await sb.table("clinical_case_sessions").select(
        "id, case_id, phase, status, percent, outcome, turn_count, "
        "started_at, last_turn_at, completed_at"
    ).eq("user_id", current_user.id).order("started_at", desc=True).limit(50).execute()
    return res.data or []


@router.post("/sessions/{session_id}/abandon", response_model=dict)
async def abandon_session(
    session_id: str,
    current_user: AuthUser = Depends(get_current_user),
):
    """Give up on a clerking.

    Not scored — a student who walks away has not been examined. The quota unit
    is not refunded either: the case was played, and refunding here would make
    the allowance meaningless.
    """
    sb = await _client()
    session = await _owned_session(sb, session_id, current_user.id)
    if session["status"] != "active":
        return {"status": session["status"]}

    await sb.table("clinical_case_sessions").update(
        {"status": "abandoned"}).eq("id", session_id).execute()
    return {"status": "abandoned"}
