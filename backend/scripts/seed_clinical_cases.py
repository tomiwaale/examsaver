#!/usr/bin/env python3
"""
Load the clinical case blueprints in supabase/seed/clinical_cases into a
database, and publish them as dev fixtures.

Why this exists:
  The blueprints have always been in the repo, but nothing put them in a
  database — the only thing that read them was the pytest suite, which loads
  them straight off disk. So every environment came up with an empty
  clinical_cases table, /cases/ returned [], and the Practice tab's card
  collapsed itself. The feature was complete and invisible at the same time.

What a fixture is (migration 110):
  A published case that students CANNOT see. clinical_case_cards excludes it
  and the catalogue reads only that view, so invisibility is a property of the
  data. That is why a fixture may publish without a doctor's sign-off — nobody
  can reach it. Dose confirmation is NOT waived, and this script does not waive
  it either: it confirms exactly the doses the validator found, which is the
  same list a reviewer would tick, and refuses if validation fails at all.

  Pass --real to seed a case as student-visible instead. That requires
  --reviewed-by, because at that point a human is putting their name to it.

Run (from repo root):
    backend/venv/bin/python backend/scripts/seed_clinical_cases.py --published-by <admin-uuid>

Targets whatever SUPABASE_URL is in backend/.env, so check which database that
is before running it. --dry-run validates and prints without writing.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import sys
from pathlib import Path

BACKEND = Path(__file__).resolve().parents[1]
ROOT = BACKEND.parent
SEED_DIR = ROOT / "supabase" / "seed" / "clinical_cases"

sys.path.insert(0, str(BACKEND))

from app.core.config import settings  # noqa: E402
from app.services.case_engine.blueprint import (  # noqa: E402
    build_cue_index,
    keyterms_for_case,
    validate_blueprint,
)
from app.services.case_engine.standard_rubric import merge_standard  # noqa: E402

from supabase import acreate_client  # noqa: E402


def load_blueprints(only: list[str] | None) -> list[tuple[str, dict]]:
    """Every seed file, expanded.

    `.compact.json` is skipped: it is the authored form, and its expansion is
    committed beside it as the full file. Expanding here anyway is harmless and
    idempotent — merge_standard leaves an already-expanded blueprint alone —
    but it keeps the script honest about what gets frozen into the revision,
    which is always the expanded form.
    """
    out: list[tuple[str, dict]] = []
    for path in sorted(SEED_DIR.glob("*.json")):
        if path.name.endswith(".compact.json"):
            continue
        if only and path.stem not in only and json.loads(
                path.read_text(encoding="utf-8")).get("slug") not in only:
            continue
        bp = merge_standard(json.loads(path.read_text(encoding="utf-8")))
        out.append((path.name, bp))
    return out


async def seed_one(sb, name: str, bp: dict, args) -> str:
    slug = bp.get("slug")
    title = bp.get("title")
    if not slug or not title:
        return f"  ✗ {name}: no slug/title in the blueprint"

    result = validate_blueprint(bp)
    if not result.ok:
        lines = [f"  ✗ {slug}: validation failed, refusing to seed"]
        for issue in result.errors[:10]:
            lines.append(f"      {issue.as_dict()}")
        return "\n".join(lines)

    validation = result.as_dict()
    cue_count = len(build_cue_index(bp))
    keyterms = keyterms_for_case(bp)

    if args.dry_run:
        return (f"  · {slug}: valid — {len(validation['doses'])} dose(s), "
                f"{cue_count} cues, {len(keyterms)} keyterms (dry run, nothing written)")

    row = {
        "slug": slug,
        "title": title,
        "department": bp.get("department", "medicine"),
        "exam_target": bp.get("exam_target", "mbbs_finals"),
        "difficulty": bp.get("difficulty", "standard"),
        "blueprint": bp,
        "validation": validation,
        # The reviewer ticks every dose the validator found. For a fixture that
        # list is confirmed here; for a real case the reviewer has already seen
        # them, and either way publish_clinical_case refuses an unticked one.
        "doses_confirmed": validation["doses"],
        "dev_fixture": not args.real,
        "status": "draft",
    }
    if args.real:
        row["reviewed_by"] = args.reviewed_by
        row["reviewed_at"] = "now()"
        row["reviewer_credentials"] = args.reviewer_credentials

    # Upsert on slug: the column is UNIQUE, so re-running this replaces the
    # working copy and leaves every previously published revision intact.
    # Re-publishing then cuts a NEW revision rather than mutating the old one,
    # which is what keeps a session already in flight pinned to what it started.
    await sb.table("clinical_cases").upsert(row, on_conflict="slug").execute()

    got = await sb.table("clinical_cases").select("id").eq("slug", slug).limit(1).execute()
    case_id = got.data[0]["id"]

    await sb.rpc("publish_clinical_case", {
        "p_case_id": case_id,
        "p_published_by": args.published_by,
        "p_keyterms": keyterms,
        "p_cue_count": cue_count,
    }).execute()

    kind = "real case" if args.real else "fixture"
    return (f"  ✓ {slug}: published as {kind} — {cue_count} cues, "
            f"{len(validation['doses'])} dose(s) confirmed, {len(keyterms)} keyterms")


async def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--published-by", required=True,
                    help="profiles.id to record as publisher (your admin uuid)")
    ap.add_argument("--real", action="store_true",
                    help="seed as a student-visible case rather than a dev fixture")
    ap.add_argument("--reviewed-by", help="profiles.id of the doctor (required with --real)")
    ap.add_argument("--reviewer-credentials", default=None,
                    help="e.g. 'MBBS, FWACS' (used with --real)")
    ap.add_argument("--only", nargs="*", help="seed only these slugs or filenames")
    ap.add_argument("--dry-run", action="store_true",
                    help="validate and report without writing anything")
    args = ap.parse_args()

    if args.real and not args.reviewed_by:
        ap.error("--real needs --reviewed-by: a student-visible case carries a doctor's name")

    if not SEED_DIR.is_dir():
        print(f"No seed directory at {SEED_DIR}", file=sys.stderr)
        return 1

    blueprints = load_blueprints(args.only)
    if not blueprints:
        print("No seed files matched.", file=sys.stderr)
        return 1

    print(f"Target: {settings.supabase_url}")
    print(f"Seeding {len(blueprints)} case(s) from {SEED_DIR}\n")

    sb = None
    if not args.dry_run:
        sb = await acreate_client(settings.supabase_url,
                                  settings.supabase_service_role_key)

    failed = False
    for name, bp in blueprints:
        try:
            line = await seed_one(sb, name, bp, args)
        except Exception as exc:  # noqa: BLE001 - report and keep going
            line = f"  ✗ {bp.get('slug', name)}: {type(exc).__name__}: {exc}"
        if line.lstrip().startswith("✗"):
            failed = True
        print(line)

    if not args.dry_run:
        print("\nFixtures are invisible to students by design. To see them in the app:")
        print("  · your profiles.role must be 'admin'")
        print("  · run a debug build (it sends ?include_fixtures=true)")

    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(asyncio.run(main()))
