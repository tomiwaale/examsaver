"""
Study material generation endpoints.
POST /api/v1/generate/mcqs
POST /api/v1/generate/flashcards
POST /api/v1/generate/fill-blank
POST /api/v1/generate/summary
POST /api/v1/generate/topic-quiz
POST /api/v1/generate/topic-preview
POST /api/v1/generate/explain
"""
from __future__ import annotations

import asyncio
import logging
from typing import Any, Literal, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from app.core.supabase_client import get_supabase, with_db_retry

from app.api.dependencies import AuthUser, get_current_user
from app.core.config import settings
from app.services import question_bank
from app.services.ai_generator.generator import (
    explain_concept,
    generate_fill_blank,
    generate_flashcards,
    generate_mcqs,
    generate_mcqs_from_topic,
    generate_summary,
)
from app.services.document_processor.embedder import (
    GroundingHit,
    search_user_chunks,
    similarity_search,
)
from app.services.plan_enforcement import (
    can_verify_questions,
    enforce_chat_quota,
    enforce_difficulty,
    enforce_fill_blank_count,
    enforce_flashcard_count,
    enforce_mcq_count,
    enforce_topic_quiz_quota,
    enforce_usmle_mode,
    get_plan_limits,
)

router = APIRouter()
logger = logging.getLogger(__name__)

Difficulty = Literal["basic", "easy", "medium", "hard"]

# Fire-and-forget bank writes; asyncio only weakly references tasks.
_bank_tasks: set[asyncio.Task] = set()


async def _get_material_subject(material_id: str, sb) -> Optional[str]:
    """Subject name for a material, used as a bank retrieval key."""
    try:
        result = await sb.table("materials") \
            .select("subjects(name)") \
            .eq("id", material_id) \
            .single() \
            .execute()
        subject = (result.data or {}).get("subjects")
        return (subject or {}).get("name") if isinstance(subject, dict) else None
    except Exception:
        return None


def _bank_questions(
    questions: list,
    *,
    user_id: str,
    material_id: str,
    subject: Optional[str],
    difficulty: str,
) -> None:
    """Store generated MCQs in the shared bank without delaying the response."""
    task = asyncio.create_task(asyncio.to_thread(
        question_bank.ingest_mcqs,
        questions,
        user_id=user_id,
        material_id=material_id,
        subject=subject,
        difficulty=difficulty,
    ))
    _bank_tasks.add(task)
    task.add_done_callback(_bank_tasks.discard)


class GenerateRequest(BaseModel):
    material_id: str
    count: Optional[int] = None
    difficulty: Difficulty = "basic"
    usmle_mode: bool = False          # Premium — clinical case vignette style


async def _get_material_text(material_id: str, user_id: str) -> str:
    """Fetch raw text, verifying the material belongs to the requesting user."""
    sb = await get_supabase()
    result = await sb.table("materials") \
        .select("raw_text, status, user_id") \
        .eq("id", material_id) \
        .single() \
        .execute()
    row = result.data
    if not row:
        raise HTTPException(404, "Material not found")
    if row["user_id"] != user_id:
        raise HTTPException(403, "Access denied")
    if row["status"] != "ready":
        raise HTTPException(409, f"Material is not ready yet (status: {row['status']})")
    if not row.get("raw_text"):
        raise HTTPException(422, "Material has no extractable text. Please re-upload the document.")
    return row["raw_text"]


@router.post("/mcqs")
async def create_mcqs(
    req: GenerateRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await get_supabase()
    limits = await get_plan_limits(current_user.id, sb)

    # Difficulty gating — 'basic' is free, everything else requires Standard+
    if req.difficulty != "basic":
        enforce_difficulty(limits)

    # USMLE mode gating — Premium only
    if req.usmle_mode:
        enforce_usmle_mode(limits)

    text = await _get_material_text(req.material_id, current_user.id)
    count = enforce_mcq_count(limits, req.count or 10)

    questions = await generate_mcqs(
        text,
        count,
        material_id=req.material_id,
        difficulty=req.difficulty,
        usmle_mode=req.usmle_mode,
        user_id=current_user.id,
        verify=can_verify_questions(limits),
    )

    set_id = await _insert_quiz_set(
        sb,
        req.material_id,
        "mcq",
        questions,
        difficulty=req.difficulty,
        usmle_mode=req.usmle_mode,
    )

    _bank_questions(
        questions,
        user_id=current_user.id,
        material_id=req.material_id,
        subject=await _get_material_subject(req.material_id, sb),
        difficulty=req.difficulty,
    )

    return {"set_id": set_id, "questions": questions, "count": len(questions)}


@router.post("/flashcards")
async def create_flashcards(
    req: GenerateRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await get_supabase()
    limits = await get_plan_limits(current_user.id, sb)

    if req.difficulty != "basic":
        enforce_difficulty(limits)

    text = await _get_material_text(req.material_id, current_user.id)
    count = enforce_flashcard_count(limits, req.count or 20)

    cards = await generate_flashcards(
        text, count, material_id=req.material_id, difficulty=req.difficulty,
        user_id=current_user.id,
    )

    set_id = await _upsert_study_set(sb, req.material_id, "flashcard", cards)
    return {"set_id": set_id, "cards": cards, "count": len(cards)}


@router.post("/fill-blank")
async def create_fill_blank(
    req: GenerateRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    sb = await get_supabase()
    limits = await get_plan_limits(current_user.id, sb)

    if req.difficulty != "basic":
        enforce_difficulty(limits)

    text = await _get_material_text(req.material_id, current_user.id)
    count = enforce_fill_blank_count(limits, req.count or 10)

    questions = await generate_fill_blank(
        text, count, material_id=req.material_id, difficulty=req.difficulty,
        user_id=current_user.id,
    )

    set_id = await _insert_quiz_set(
        sb,
        req.material_id,
        "fill_blank",
        questions,
        difficulty=req.difficulty,
    )
    return {"set_id": set_id, "questions": questions, "count": len(questions)}


@router.post("/summary")
async def create_summary(
    req: GenerateRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    # Summary is always free — no plan enforcement
    text = await _get_material_text(req.material_id, current_user.id)

    sb = await get_supabase()
    summary = await generate_summary(
        text, material_id=req.material_id, user_id=current_user.id
    )

    await sb.table("summaries").upsert({
        "material_id": req.material_id,
        "content": summary,
    }, on_conflict="material_id").execute()
    set_id = await _upsert_study_set(
        sb,
        req.material_id,
        "summary",
        [{"content": summary}],
    )
    return {"set_id": set_id, "summary": summary}


async def _upsert_study_set(sb, material_id: str, kind: str, items: list) -> str:
    """One row per (material, type) — used by flashcards and summaries only.

    Flashcard decks keep a single row because card_reviews (SM-2 state) is
    keyed by study_set_id; a new row per generation would reset every card's
    review schedule. Summaries aren't quizzes, so there is nothing to redo.
    Quizzes go through _insert_quiz_set instead.
    """
    import uuid
    existing = await sb.table("study_sets") \
        .select("id, items") \
        .eq("material_id", material_id) \
        .eq("type", kind) \
        .order("created_at", desc=True) \
        .limit(1) \
        .execute()
    if existing.data:
        set_id = existing.data[0]["id"]
        if kind == "flashcard":
            items = _carry_over_card_ids(existing.data[0].get("items"), items)
        await with_db_retry(
            lambda: sb.table("study_sets").update({
                "items": items,
                "question_count": len(items),
                "updated_at": _now_iso(),
            }).eq("id", set_id).execute(),
            description=f"Updating {kind} set {set_id}",
        )
        if kind == "flashcard":
            await _drop_stranded_card_reviews(sb, set_id, items)
        return set_id
    set_id = str(uuid.uuid4())
    new_row = {
        "id": set_id,
        "material_id": material_id,
        "type": kind,
        "items": items,
        "question_count": len(items),
    }
    await with_db_retry(
        lambda: sb.table("study_sets").upsert(new_row).execute(),
        description=f"Saving {kind} set {set_id}",
    )
    return set_id


def _card_key(card: Any) -> str:
    """Identity of a flashcard across regenerations: its prompt."""
    if not isinstance(card, dict):
        return ""
    return " ".join(str(card.get("front") or "").split()).casefold()


def _carry_over_card_ids(old_items: Any, new_items: list) -> list:
    """Give regenerated cards the ids their earlier versions had.

    Overwriting a deck in place keeps card_reviews attached to the set, but the
    generator mints a fresh uuid per card, so without this every card's SM-2
    schedule is stranded on an id that no longer exists — and those rows stay
    due forever, inflating the home queue with cards no session can show.
    """
    if not isinstance(old_items, list):
        return new_items

    ids_by_key: dict[str, str] = {}
    for old in old_items:
        key = _card_key(old)
        card_id = old.get("id") if isinstance(old, dict) else None
        if key and card_id:
            ids_by_key.setdefault(key, str(card_id))

    carried: list = []
    used: set[str] = set()
    for card in new_items:
        if not isinstance(card, dict):
            carried.append(card)
            continue
        previous_id = ids_by_key.get(_card_key(card))
        if previous_id and previous_id not in used:
            used.add(previous_id)
            carried.append({**card, "id": previous_id})
        else:
            carried.append(card)
    return carried


async def _drop_stranded_card_reviews(sb, set_id: str, items: list) -> None:
    """Delete SM-2 rows for cards this deck no longer contains.

    They can never be reviewed again, so they would otherwise sit permanently
    past due in every due-card count.
    """
    live_ids = [
        str(card["id"])
        for card in items
        if isinstance(card, dict) and card.get("id")
    ]
    if not live_ids:
        return
    await sb.table("card_reviews").delete().eq("study_set_id", set_id).not_.in_(
        "card_id", live_ids
    ).execute()


async def _insert_quiz_set(
    sb,
    material_id: str,
    kind: str,
    items: list,
    *,
    difficulty: str,
    usmle_mode: bool = False,
) -> str:
    """Save a generated quiz as a NEW row so the user keeps every version.

    Each mcq / fill_blank generation becomes its own saved quiz the user can
    find in their library and redo later — regenerating never overwrites an
    earlier quiz.
    """
    import uuid
    material_title = await _get_material_title(material_id, sb)
    set_id = str(uuid.uuid4())
    row = {
        "id": set_id,
        "material_id": material_id,
        "type": kind,
        "items": items,
        "title": _default_quiz_title(
            material_title,
            kind,
            len(items),
            difficulty=difficulty,
            usmle_mode=usmle_mode,
        ),
        "difficulty": difficulty,
        "usmle_mode": usmle_mode,
        "question_count": len(items),
    }
    # upsert, not insert: the id is minted here, so a retry after a lost
    # response re-writes the same row instead of colliding with it.
    await with_db_retry(
        lambda: sb.table("study_sets").upsert(row).execute(),
        description=f"Saving {kind} set {set_id}",
    )
    return set_id


def _default_quiz_title(
    material_title: str,
    kind: str,
    count: int,
    *,
    difficulty: str,
    usmle_mode: bool,
) -> str:
    """e.g. "Pharmacology — Hard · 20 questions". Users can rename it later."""
    base = (material_title or "").strip() or "Untitled"
    parts = [difficulty.capitalize() if difficulty else "Basic"]
    if usmle_mode:
        parts.append("USMLE")
    parts.append(f"{count} {'question' if count == 1 else 'questions'}")
    if kind == "fill_blank":
        parts.append("fill-in-the-blank")
    return f"{base} — {' · '.join(parts)}"


async def _get_material_title(material_id: str, sb) -> str:
    try:
        result = await sb.table("materials") \
            .select("title") \
            .eq("id", material_id) \
            .single() \
            .execute()
        return (result.data or {}).get("title") or ""
    except Exception:
        return ""


def _now_iso() -> str:
    from datetime import datetime, timezone
    return datetime.now(timezone.utc).isoformat()


# ═════════════════════════════════════════════════════════════════════════════
# Topic quizzes — study without uploading anything
#
# The entire product is keyed on material_id, so rather than build a parallel
# storage path a topic quiz creates a real material (source='topic') and a real
# study_set. Saved quizzes, spaced re-review, chat, sharing and challenges then
# work on it with no extra plumbing.
#
# Generation is grounded in the user's own uploads whenever their library
# actually covers the topic — that is the whole difference between this and
# asking a chatbot for ten questions.
# ═════════════════════════════════════════════════════════════════════════════

# Enough chunks to characterise a topic without crowding out the instructions.
_TOPIC_GROUNDING_CHUNKS = 8
_EXPLAIN_GROUNDING_CHUNKS = 6

# Below this the nearest chunk is just the least-unrelated thing in the
# library, and grounding on it produces worse questions than general knowledge.
_GROUNDING_THRESHOLD = 0.62

_MAX_TOPIC_LEN = 200

# The explainer is fed whole questions, not just terms — the "Explain this"
# chip on a missed answer sends the question verbatim, and a USMLE clinical
# vignette runs to several hundred characters. Capping this at _MAX_TOPIC_LEN
# would 422 exactly the questions users most need explained.
_MAX_CONCEPT_LEN = 1500


def _clean_topic(raw: str, max_len: int = _MAX_TOPIC_LEN) -> str:
    """Collapse whitespace and cap length. Raises 422 on an empty input."""
    topic = " ".join((raw or "").split())[:max_len].strip()
    if len(topic) < 2:
        raise HTTPException(422, "Please enter at least 2 characters.")
    return topic


def _material_title_for(topic: str) -> str:
    return topic if len(topic) <= 80 else f"{topic[:77].rstrip()}…"


def _grounding_sources(hits: list[GroundingHit]) -> list[dict]:
    """Distinct materials behind a set of hits, strongest first."""
    seen: dict[str, dict] = {}
    for hit in hits:
        existing = seen.get(hit.material_id)
        if existing is None or hit.similarity > existing["similarity"]:
            seen[hit.material_id] = {
                "material_id": hit.material_id,
                "title": hit.material_title,
                "similarity": round(hit.similarity, 4),
            }
    return sorted(seen.values(), key=lambda s: s["similarity"], reverse=True)


async def _find_grounding(
    query: str,
    user_id: str,
    sb,
    *,
    top_k: int,
) -> list[GroundingHit]:
    """Retrieve supporting chunks from the user's library.

    Never raises: a user whose embedding quota was exhausted at upload time,
    or whose library is empty, should still get their quiz — just an
    ungrounded one.
    """
    try:
        # Embedding the query costs a Gemini call, and the topic sheet fires
        # this on a debounce as the user types. Someone with an empty library
        # can never be grounded, so settle that with a free count first —
        # which is exactly the new user who lives in this sheet.
        if not await _has_uploaded_materials(user_id, sb):
            return []

        return await search_user_chunks(
            query=query,
            user_id=user_id,
            supabase=sb,
            top_k=top_k,
            min_similarity=_GROUNDING_THRESHOLD,
        )
    except Exception as exc:
        logger.warning("Grounding search failed for %r: %s", query[:60], exc)
        return []


async def _has_uploaded_materials(user_id: str, sb) -> bool:
    """Whether the user has anything that could ground a generation.

    Topic-generated materials are excluded: they carry no embeddings, so they
    can never be retrieved, and counting them would send us into a pointless
    embedding call for a user who has only ever typed topics.
    """
    result = await sb.table("materials") \
        .select("id", count="exact") \
        .eq("user_id", user_id) \
        .eq("status", "ready") \
        .eq("source", "upload") \
        .is_("org_id", "null") \
        .limit(1) \
        .execute()
    return bool(getattr(result, "count", 0))


def _topic_raw_text(topic: str, context: str, questions: list) -> str:
    """Body text for the generated material.

    A topic is only a few words, and downstream generation (flashcards, a
    summary, chat) reads `raw_text`. Persisting the retrieved context plus the
    generated Q&A leaves the material with enough substance to be a real study
    document rather than a dead-end row.
    """
    parts = [f"Topic: {topic}"]
    if context:
        parts.append("Source extracts from your materials:\n" + context)

    rendered: list[str] = []
    for i, q in enumerate(questions, start=1):
        options = q.get("options") or []
        correct_index = q.get("correct_index")
        answer = (
            options[correct_index]
            if isinstance(correct_index, int) and 0 <= correct_index < len(options)
            else ""
        )
        block = [f"Q{i}. {q.get('question', '')}"]
        if answer:
            block.append(f"Answer: {answer}")
        if q.get("explanation"):
            block.append(f"Explanation: {q['explanation']}")
        rendered.append("\n".join(block))

    if rendered:
        parts.append("Generated questions:\n\n" + "\n\n".join(rendered))
    return "\n\n".join(parts)


def _concept_key(concept: str) -> str:
    """Stable cache key for a concept.

    Normalised before hashing so "The Krebs cycle", "krebs cycle" and
    "Krebs cycle?" all resolve to one cached answer rather than three.
    """
    import hashlib
    normalised = " ".join(concept.lower().split()).strip(" .?!:;,")
    return hashlib.sha256(normalised.encode("utf-8")).hexdigest()


async def _cached_explanation(user_id: str, key: str, sb) -> Optional[dict]:
    """Return a previously generated explanation, or None.

    Never raises: a cache that is unreachable — or a database that has not run
    migration 076 yet — must degrade to regenerating, not to a failed request.
    """
    try:
        result = await sb.table("concept_explanations") \
            .select("id, concept, explanation, grounded, sources, is_saved, view_count, created_at") \
            .eq("user_id", user_id) \
            .eq("concept_key", key) \
            .maybe_single() \
            .execute()
        return getattr(result, "data", None)
    except Exception as exc:
        logger.warning("Explanation cache read failed for %s: %s", user_id, exc)
        return None


async def _store_explanation(
    user_id: str,
    key: str,
    concept: str,
    explanation: str,
    sources: list[dict],
    material_id: Optional[str],
    sb,
) -> Optional[str]:
    """Persist a generated explanation. Returns its id, or None if it failed.

    A failed write costs a repeat generation later; it must never lose the
    answer the user is waiting on, so this swallows its errors.
    """
    try:
        result = await sb.table("concept_explanations").upsert({
            "user_id": user_id,
            "concept": concept,
            "concept_key": key,
            "material_id": material_id,
            "explanation": explanation,
            "grounded": bool(sources),
            "sources": sources,
            # view_count is intentionally absent: it DEFAULTs on insert and is
            # left alone on conflict, so a regenerate doesn't wipe the count.
            # is_saved is absent for the same reason — regenerating an
            # explanation must not silently unsave it.
        }, on_conflict="user_id,concept_key").execute()
        rows = getattr(result, "data", None) or []
        if rows and rows[0].get("id"):
            return rows[0]["id"]

        # No representation came back. The row is written either way, and the
        # id is what lets the sheet offer Save, so read it rather than
        # returning None and quietly disabling the button. The id can't be
        # generated up front: on conflict it would rewrite the primary key of
        # the existing row.
        lookup = await sb.table("concept_explanations") \
            .select("id") \
            .eq("user_id", user_id) \
            .eq("concept_key", key) \
            .maybe_single() \
            .execute()
        return (getattr(lookup, "data", None) or {}).get("id")
    except Exception as exc:
        logger.warning("Explanation cache write failed for %s: %s", user_id, exc)
        return None


class TopicPreviewRequest(BaseModel):
    topic: str = Field(..., max_length=_MAX_TOPIC_LEN)


class TopicQuizRequest(BaseModel):
    topic: str = Field(..., max_length=_MAX_TOPIC_LEN)
    count: Optional[int] = None
    difficulty: Difficulty = "basic"
    # Explicit opt-out so a user can ask for general-knowledge questions even
    # when their own notes cover the topic.
    use_my_materials: bool = True


class ExplainRequest(BaseModel):
    concept: str = Field(..., max_length=_MAX_CONCEPT_LEN)
    # Set when the request comes from inside a material (e.g. a missed question
    # on a quiz) — grounding is then scoped to that document.
    material_id: Optional[str] = None
    # Skip the cache and pay for a fresh answer. The button that sets this is
    # there for the case the cache cannot detect: an explanation generated
    # before the user uploaded notes that now cover the concept.
    force_refresh: bool = False


@router.post("/topic-preview")
async def preview_topic(
    req: TopicPreviewRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """Which of the user's materials cover this topic, if any.

    Called as the user types so the sheet can offer "use my notes" before
    spending a generation. One embedding call — cheap enough to run on a
    debounce, and it never touches the topic-quiz quota.
    """
    topic = _clean_topic(req.topic)
    sb = await get_supabase()

    hits = await _find_grounding(
        topic, current_user.id, sb, top_k=_TOPIC_GROUNDING_CHUNKS
    )
    sources = _grounding_sources(hits)

    limits = await get_plan_limits(current_user.id, sb)
    remaining = (
        -1
        if limits.topic_quizzes_per_month == -1
        else max(0, limits.topic_quizzes_per_month - limits.topic_quizzes_used)
    )

    return {
        "grounded": bool(sources),
        "sources": sources,
        "quota_remaining": remaining,
        "quota_limit": limits.topic_quizzes_per_month,
    }


@router.post("/topic-quiz")
async def create_topic_quiz(
    req: TopicQuizRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    topic = _clean_topic(req.topic)
    sb = await get_supabase()
    limits = await get_plan_limits(current_user.id, sb)

    if req.difficulty != "basic":
        enforce_difficulty(limits)
    enforce_topic_quiz_quota(limits)

    count = enforce_mcq_count(limits, req.count or 10)

    hits = (
        await _find_grounding(topic, current_user.id, sb, top_k=_TOPIC_GROUNDING_CHUNKS)
        if req.use_my_materials
        else []
    )
    context = "\n\n---\n\n".join(h.content for h in hits)
    sources = _grounding_sources(hits)

    questions = await generate_mcqs_from_topic(
        topic,
        count,
        user_id=current_user.id,
        context=context or None,
        difficulty=req.difficulty,
        verify=can_verify_questions(limits),
    )
    if not questions:
        raise HTTPException(502, "Couldn't generate questions for that topic. Try rephrasing it.")

    # Persist as a material first — _insert_quiz_set reads its title, and the
    # study_sets FK requires the row to exist. The id is generated here rather
    # than read back from the insert, matching the upload route.
    import uuid
    material_id = str(uuid.uuid4())
    await sb.table("materials").insert({
        "id": material_id,
        "user_id": current_user.id,
        "title": _material_title_for(topic),
        "source": "topic",
        "status": "ready",
        "raw_text": _topic_raw_text(topic, context, questions),
    }).execute()

    try:
        set_id = await _insert_quiz_set(
            sb,
            material_id,
            "mcq",
            questions,
            difficulty=req.difficulty,
        )
    except Exception:
        # The material is only worth keeping because of the quiz attached to
        # it. Leaving it behind would put a row named after the user's topic in
        # their materials list with nothing inside it.
        try:
            await sb.table("materials").delete().eq("id", material_id).execute()
        except Exception as cleanup_exc:
            logger.warning(
                "Failed to clean up orphaned topic material %s: %s",
                material_id, cleanup_exc,
            )
        raise

    # Quota first, banking second: the counter is what protects the upload
    # paywall, so it must not be skipped if the fire-and-forget bank write dies.
    try:
        await sb.rpc("increment_topic_quiz_count", {"p_user_id": current_user.id}).execute()
    except Exception as exc:
        logger.warning("topic quiz counter failed for %s: %s", current_user.id, exc)

    _bank_questions(
        questions,
        user_id=current_user.id,
        material_id=material_id,
        subject=None,
        difficulty=req.difficulty,
    )

    return {
        "set_id": set_id,
        "material_id": material_id,
        "questions": questions,
        "count": len(questions),
        "grounded": bool(sources),
        "sources": sources,
    }


@router.post("/explain")
async def explain(
    req: ExplainRequest,
    current_user: AuthUser = Depends(get_current_user),
):
    """Explain a concept, grounded in the user's notes where they cover it.

    Metered on the chat quota rather than its own: this is the same
    "ask the AI a question" shape as document chat, and giving it a separate
    free allowance would just reopen the hole that quota exists to close.
    """
    concept = _clean_topic(req.concept, max_len=_MAX_CONCEPT_LEN)
    sb = await get_supabase()
    key = _concept_key(concept)

    # Cache first, and deliberately before the quota check: re-reading an
    # explanation you already paid for should keep working after you have run
    # out of prompts for the month. Nothing here calls Gemini.
    if not req.force_refresh:
        cached = await _cached_explanation(current_user.id, key, sb)
        if cached:
            try:
                await sb.table("concept_explanations") \
                    .update({"view_count": (cached.get("view_count") or 1) + 1}) \
                    .eq("id", cached["id"]) \
                    .execute()
            except Exception:
                pass  # A stat is never worth failing a served answer over.

            return {
                "id": cached["id"],
                "concept": cached.get("concept") or concept,
                "explanation": cached["explanation"],
                "grounded": bool(cached.get("grounded")),
                "sources": cached.get("sources") or [],
                "is_saved": bool(cached.get("is_saved")),
                "cached": True,
                "created_at": cached.get("created_at"),
            }

    limits = await get_plan_limits(current_user.id, sb)
    enforce_chat_quota(limits)

    sources: list[dict] = []
    context = ""

    if req.material_id:
        # Asked from inside a document — that document is the context, and
        # ownership is verified by the same helper the other routes use.
        await _get_material_text(req.material_id, current_user.id)
        try:
            chunks = await similarity_search(
                query=concept,
                material_id=req.material_id,
                supabase=sb,
                top_k=_EXPLAIN_GROUNDING_CHUNKS,
            )
        except Exception as exc:
            logger.warning("Scoped grounding failed for %s: %s", req.material_id, exc)
            chunks = []
        if chunks:
            context = "\n\n---\n\n".join(chunks)
            sources = [{
                "material_id": req.material_id,
                "title": await _get_material_title(req.material_id, sb),
                "similarity": 1.0,
            }]

    if not context:
        # Either no material was named, or the named one had nothing to say —
        # a topic-generated material has no embeddings at all, and an upload
        # whose embedding quota ran out behaves the same way. The rest of the
        # user's library may still cover the concept, so widen rather than
        # dropping straight to general knowledge.
        hits = await _find_grounding(
            concept, current_user.id, sb, top_k=_EXPLAIN_GROUNDING_CHUNKS
        )
        context = "\n\n---\n\n".join(h.content for h in hits)
        sources = _grounding_sources(hits)

    explanation = await explain_concept(
        concept,
        user_id=current_user.id,
        context=context or None,
    )

    try:
        await sb.rpc("increment_chat_count", {"p_user_id": current_user.id}).execute()
    except Exception as exc:
        logger.warning("chat counter failed for %s: %s", current_user.id, exc)

    explanation_id = await _store_explanation(
        current_user.id,
        key,
        concept,
        explanation,
        sources,
        # Only attribute the material when it actually supplied the context.
        req.material_id if (sources and req.material_id) else None,
        sb,
    )

    return {
        "id": explanation_id,
        "concept": concept,
        "explanation": explanation,
        "grounded": bool(sources),
        "sources": sources,
        "is_saved": False,
        "cached": False,
    }
