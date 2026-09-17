"""
The viva, as one flow that two front doors share.

The HTTP route and the LiveKit voice worker both put a student in front of the
same consultant. Everything that decides what is asked, what is recorded and
when the viva ends lives HERE, so the spoken viva and the typed one cannot
drift into two different examinations — which is the failure that matters,
because the mark is computed from what this module writes.

The callers keep only what is genuinely theirs: the route owns auth and HTTP
status, the worker owns the room and the microphone. Neither owns the exam.

Nothing in here judges an answer. Verdicts are computed once, at `finish`,
because the harshness floor is a fraction of everything ruled on and needs the
whole set — and because telling a student mid-viva would change what they say
next.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Optional

from . import consultant


# What the consultant says before the student presents, spoken by the voice
# worker. The app shows its own copy of these words in `_PresentPrompt`,
# because a Dart widget cannot read a Python constant — keep the two in step by
# hand, or the student reads one thing and hears another.
PRESENTATION_PROMPT = (
    "Right. Present your case to me, please. Start with age, sex and "
    "occupation, then the presenting complaint and its duration. "
    "Keep it to a minute."
)


@dataclass
class VivaTurn:
    """What the consultant says, and where that leaves the session."""
    consultant: str
    phase: str
    question_id: Optional[str] = None
    question_index: int = 0
    question_total: int = 0
    finished: bool = False


def record_submission(existing: Any, item_id: str, text: str, loaded,
                      *, append: bool = False) -> list[dict]:
    """Store what the student actually produced for a judged item.

    Ids alone are not enough: `scoring` needs to know an item was submitted, and
    the judge needs the text. Both live here.
    """
    rows = [dict(r) for r in (existing or []) if isinstance(r, dict)]
    if item_id not in loaded.rubric.items:
        return rows
    for row in rows:
        if row.get("item_id") == item_id:
            row["text"] = (row.get("text", "") + "\n\n" + text).strip() if append else text
            return rows
    rows.append({"item_id": item_id, "text": text})
    return rows


def question_from(row: dict, loaded) -> consultant.VivaQuestion:
    """Rehydrate a planned question, pulling its model answer from the blueprint.

    The model answer is NOT stored on the session: the plan is written to a row
    the student can read, and the expected answer is exactly what they must not
    see before they give theirs.
    """
    model_answer = ""
    for entry in loaded.blueprint.get("viva") or []:
        if isinstance(entry, dict) and entry.get("id") == row.get("id"):
            model_answer = entry.get("model_answer") or ""
            break
    if not model_answer and row.get("rubric_id"):
        label = loaded.rubric.label(row["rubric_id"])
        model_answer = (f'The student should acknowledge the omission — "{label}" — '
                        "and explain why it matters in this case.")
    return consultant.VivaQuestion(
        id=row.get("id") or "q", question=row.get("question") or "",
        model_answer=model_answer, kind=row.get("kind") or "bank",
        rubric_id=row.get("rubric_id"))


async def finish_viva(sb, session_id: str, submissions: list) -> None:
    await sb.table("clinical_case_sessions").update({
        "phase": "report", "submissions": submissions, "last_turn_at": "now()",
    }).eq("id", session_id).execute()


async def present(sb, session: dict, loaded, summary: str, *, user_id: str,
                  client_turn_id: Optional[str], chat, model_chain) -> VivaTurn:
    """The student presents, and the viva is planned.

    The plan is computed HERE, once, and stored. Recomputing it per question
    would let a later match change which questions get asked, so two runs of the
    same clerking would not be comparable — and a student could discover the
    gaps by answering badly.
    """
    session_id = session["id"]
    plan = consultant.plan_questions(
        loaded.blueprint, loaded.rubric, session.get("matched_rubric") or {})

    # The presentation is a judged item, so record that it was submitted at all:
    # "judge silence is an accept" applies only to things the student produced.
    submissions = record_submission(session.get("submissions"), "summary_quality",
                                    summary, loaded)

    await sb.table("clinical_case_turns").insert([
        {"session_id": session_id, "role": "student", "phase": "presentation",
         "content": summary, "client_turn_id": client_turn_id,
         "matched_rubric_ids": []},
    ]).execute()

    system = consultant.build_system(
        loaded.section("viva"), loaded.rubric, session.get("matched_rubric") or {})

    if not plan:
        await finish_viva(sb, session_id, submissions)
        return VivaTurn(consultant="Thank you. That is all.", phase="report",
                        finished=True)

    question = await consultant.ask(
        plan[0], system, chat=chat, model_chain=model_chain,
        user_id=user_id, case_id=loaded.case_id,
        context="This is the first question after their presentation.",
    )

    await sb.table("clinical_case_sessions").update({
        "phase": "viva",
        "submissions": submissions,
        "viva_plan": [q.as_dict() for q in plan],
        "viva_index": 0,
        "last_turn_at": "now()",
    }).eq("id", session_id).execute()

    await sb.table("clinical_case_turns").insert({
        "session_id": session_id, "role": "consultant", "phase": "viva",
        "content": question, "render_source": "model",
        "matched_rubric_ids": []}).execute()

    return VivaTurn(consultant=question, question_id=plan[0].id,
                    question_index=0, question_total=len(plan), phase="viva")


async def answer(sb, session: dict, loaded, text: str, *, user_id: str,
                 client_turn_id: Optional[str], chat, model_chain) -> VivaTurn:
    """One viva answer, then the next question.

    Reaction and the next question are two separate model calls. A single call
    doing both lets the model choose what to ask next, and selection is
    deterministic on purpose.

    The answer is persisted BEFORE either call, so a dead connection costs prose
    and never the answer the judge will rule on.
    """
    session_id = session["id"]
    plan_rows = session.get("viva_plan") or []
    index = int(session.get("viva_index") or 0)
    if index >= len(plan_rows):
        await finish_viva(sb, session_id, session.get("submissions") or [])
        return VivaTurn(consultant="Thank you. That is all.", phase="report",
                        finished=True)

    current = question_from(plan_rows[index], loaded)

    # Persist first. Everything after this point is prose.
    await sb.table("clinical_case_turns").insert({
        "session_id": session_id, "role": "student", "phase": "viva",
        "content": text, "client_turn_id": client_turn_id,
        "matched_rubric_ids": [current.rubric_id] if current.rubric_id else []}).execute()

    # Viva answers accumulate into one body of text: the judge rules on the
    # student's performance across the viva, not question by question.
    submissions = record_submission(session.get("submissions"), "viva_performance",
                                    text, loaded, append=True)

    system = consultant.build_system(
        loaded.section("viva"), loaded.rubric, session.get("matched_rubric") or {})

    reaction = await consultant.react(
        text, current, system, chat=chat, model_chain=model_chain,
        user_id=user_id, case_id=loaded.case_id)

    nxt = index + 1
    if nxt >= len(plan_rows):
        await finish_viva(sb, session_id, submissions)
        closing = (reaction + " That is all, thank you.").strip()
        await sb.table("clinical_case_turns").insert({
            "session_id": session_id, "role": "consultant", "phase": "viva",
            "content": closing, "render_source": "model",
            "matched_rubric_ids": []}).execute()
        return VivaTurn(consultant=closing, question_index=index,
                        question_total=len(plan_rows), phase="report", finished=True)

    following = question_from(plan_rows[nxt], loaded)
    question = await consultant.ask(
        following, system, chat=chat, model_chain=model_chain,
        user_id=user_id, case_id=loaded.case_id)

    spoken = (reaction + "\n\n" + question).strip() if reaction else question

    await sb.table("clinical_case_sessions").update({
        "viva_index": nxt, "submissions": submissions, "last_turn_at": "now()",
    }).eq("id", session_id).execute()

    await sb.table("clinical_case_turns").insert({
        "session_id": session_id, "role": "consultant", "phase": "viva",
        "content": spoken, "render_source": "model",
        "matched_rubric_ids": []}).execute()

    return VivaTurn(consultant=spoken, question_id=following.id,
                    question_index=nxt, question_total=len(plan_rows), phase="viva")
