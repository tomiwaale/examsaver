"""
Engine bench — drive the clinical case engine by hand, with no model involved.

    ./.venv/bin/python devtools/bench.py       then open http://127.0.0.1:8765

Everything the conversation engine needs EXCEPT the model is already built:
matching, the leak check, the rubric, the scorer. And the path they form is not
a stub — it is the `verbatim` render path, which is the majority of turns by
design and the fallback for every rejected one. So this bench is a real, if
mute, clerking: type what a student would say, get back exactly the words the
blueprint authorises, and watch the mark move.

Deliberately stdlib-only and separate from the FastAPI app. It has to run when
the app cannot (the venv is missing `trafilatura`, which `documents.py` imports
at module scope), and a dev tool that shares the app's import graph is a dev
tool that breaks whenever the app does.

No database either: it reads the seed JSON straight off disk, so it works
offline and against whatever is in the working tree rather than what was last
published.
"""
from __future__ import annotations

import json
import os
import sys
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from app.services.case_engine.blueprint import iter_content, rubric_index  # noqa: E402
from app.services.case_engine.lexicon import build_lexicon  # noqa: E402
from app.services.case_engine.matcher import compile_matcher  # noqa: E402
from app.services.case_engine.scoring import score_session  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
SEED_DIR = os.path.join(HERE, "..", "..", "supabase", "seed", "clinical_cases")
PORT = int(os.environ.get("BENCH_PORT", "8765"))

# What the patient says when nothing matched. In the real engine this turn goes
# to the classifier; here it is the honest end of the deterministic path, and
# labelling it as such is the point of the bench.
UNKNOWN_REPLY = "I don't understand, doctor."


def load_cases() -> dict[str, dict]:
    cases = {}
    for name in sorted(os.listdir(SEED_DIR)):
        if name.endswith(".json"):
            with open(os.path.join(SEED_DIR, name), encoding="utf-8") as fh:
                bp = json.load(fh)
            cases[bp["slug"]] = bp
    return cases


class Case:
    """A loaded case plus the indexes the engine derives from it."""

    def __init__(self, bp: dict):
        self.bp = bp
        self.rubric = rubric_index(bp)
        self.matcher = compile_matcher(bp)
        self.content = {e["id"]: e for _p, e in iter_content(bp) if e.get("id")}
        self.lexicons = {}

    def lexicon(self, phase: str):
        if phase not in self.lexicons:
            self.lexicons[phase] = build_lexicon(self.bp, phase)
        return self.lexicons[phase]

    def reply_for(self, content_id: str) -> tuple[str, str]:
        """(text, who said it). Verbatim from the blueprint, no model."""
        entry = self.content.get(content_id) or {}
        if entry.get("patient_says"):
            return entry["patient_says"], "patient"
        if entry.get("finding"):
            return entry["finding"], "examiner"
        if entry.get("result"):
            label = entry.get("label", "Result")
            return f"{label}: {entry['result']}", "examiner"
        return UNKNOWN_REPLY, "patient"


CASES = {slug: Case(bp) for slug, bp in load_cases().items()}
SESSIONS: dict[str, dict] = {}


def new_session(slug: str) -> dict:
    session = {
        "id": str(uuid.uuid4()),
        "slug": slug,
        "phase": "hpc",
        "matched": {},      # rubric_id -> {confidence, evidence}
        "penalties": [],
        "submissions": [],
        "turns": [],
    }
    SESSIONS[session["id"]] = session
    return session


def take_turn(session: dict, utterance: str, scope: bool) -> dict:
    case = CASES[session["slug"]]
    phases = [session["phase"]] if scope else None
    hits = case.matcher.match(utterance, phases=phases)

    session["turns"].append({"role": "student", "text": utterance})
    results = []

    for hit in hits:
        entry = case.content.get(hit.content_id) or {}
        rid = entry.get("rubric_id")
        item = case.rubric.get(rid) if rid else None
        kind = item.get("kind") if item else None

        if kind in ("harmful", "wasteful"):
            if not any(p["rubric_id"] == rid for p in session["penalties"]):
                session["penalties"].append({"rubric_id": rid})
        elif rid and hit.confidence > session["matched"].get(rid, {}).get("confidence", 0):
            session["matched"][rid] = {"confidence": hit.confidence, "evidence": utterance}

        text, who = case.reply_for(hit.content_id)
        # The leak check run over the AUTHORED text, which must always pass —
        # it is what a rejected model turn falls back to.
        report = case.lexicon(session["phase"]).check(text)
        session["turns"].append({"role": who, "text": text, "source": "verbatim"})

        results.append({
            "content_id": hit.content_id,
            "tier": hit.tier,
            "confidence": round(hit.confidence, 2),
            "cue": hit.cue,
            "phase": hit.phase,
            "rubric_id": rid,
            "rubric_label": item.get("label") if item else None,
            "kind": kind,
            "weight": item.get("weight") or item.get("penalty_weight") if item else None,
            "critical": bool(rid and case.rubric.is_critical(rid)),
            "reply": text,
            "who": who,
            "leak_ok": report.ok,
        })

    if not hits:
        session["turns"].append({"role": "patient", "text": UNKNOWN_REPLY,
                                 "source": "fallback"})

    return {"matches": results, "unmatched": not hits}


def score_of(session: dict) -> dict:
    case = CASES[session["slug"]]
    card = score_session(case.bp, session["matched"], session["penalties"],
                         [], submissions=session["submissions"])
    payload = card.as_dict()
    payload["per_phase"] = {
        phase: {**res, "label": phase.replace("_", " ")}
        for phase, res in payload["per_phase"].items()
        if res["available"] > 0
    }
    payload["critical_labels"] = [case.rubric.label(c) for c in card.critical_misses]
    return payload


def case_summary(slug: str) -> dict:
    case = CASES[slug]
    by_phase = {}
    for item in case.rubric.items.values():
        by_phase.setdefault(item["phase"], []).append({
            "id": item["id"], "label": item.get("label"), "kind": item.get("kind"),
            "weight": item.get("weight") or item.get("penalty_weight"),
            "critical": case.rubric.is_critical(item["id"]),
        })
    return {
        "slug": slug,
        "title": case.bp["title"],
        "department": case.bp["department"],
        "cues": len(case.matcher.cues),
        "rubric_items": len(case.rubric.items),
        "phases": [p for p in case.rubric.phase_weights],
        "phase_weights": case.rubric.phase_weights,
        "rubric_by_phase": by_phase,
        "keyterms": list(case.bp.get("asr_keyterms") or []),
    }


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):  # quiet
        pass

    def _send(self, payload, status=200, ctype="application/json"):
        body = (json.dumps(payload) if ctype == "application/json" else payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", ctype + "; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = urlparse(self.path).path
        if path in ("/", "/index.html"):
            with open(os.path.join(HERE, "bench.html"), encoding="utf-8") as fh:
                return self._send(fh.read(), ctype="text/html")
        if path == "/api/cases":
            return self._send([case_summary(s) for s in CASES])
        self._send({"error": "not found"}, 404)

    def do_POST(self):
        path = urlparse(self.path).path
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length) or b"{}")

        if path == "/api/session":
            slug = body.get("slug") or next(iter(CASES))
            session = new_session(slug)
            return self._send({"session_id": session["id"], "phase": session["phase"],
                               "score": score_of(session)})

        if path == "/api/turn":
            session = SESSIONS.get(body.get("session_id"))
            if not session:
                return self._send({"error": "no such session"}, 404)
            utterance = (body.get("utterance") or "").strip()
            if not utterance:
                return self._send({"error": "empty"}, 400)
            result = take_turn(session, utterance, bool(body.get("scope")))
            result["score"] = score_of(session)
            result["turns"] = session["turns"][-8:]
            result["matched_count"] = len(session["matched"])
            result["penalties"] = [p["rubric_id"] for p in session["penalties"]]
            return self._send(result)

        if path == "/api/phase":
            session = SESSIONS.get(body.get("session_id"))
            if not session:
                return self._send({"error": "no such session"}, 404)
            session["phase"] = body.get("phase") or session["phase"]
            return self._send({"phase": session["phase"]})

        if path == "/api/submit":
            # Mark a judged item as submitted, so the "silence is an accept"
            # rule can be seen working.
            session = SESSIONS.get(body.get("session_id"))
            if not session:
                return self._send({"error": "no such session"}, 404)
            item = body.get("item_id")
            if item and item not in session["submissions"]:
                session["submissions"].append(item)
            return self._send({"submissions": session["submissions"],
                               "score": score_of(session)})

        if path == "/api/leak":
            case = CASES.get(body.get("slug")) or next(iter(CASES.values()))
            lex = case.lexicon(body.get("phase") or "hpc")
            return self._send(lex.check(body.get("text") or "").as_dict())

        self._send({"error": "not found"}, 404)


if __name__ == "__main__":
    print(f"engine bench: http://127.0.0.1:{PORT}")
    print(f"cases loaded: {', '.join(CASES)}")
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
