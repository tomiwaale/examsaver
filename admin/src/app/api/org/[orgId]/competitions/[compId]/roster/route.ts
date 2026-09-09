import { NextRequest, NextResponse } from "next/server";
import { assertOrgRole } from "@/lib/org-auth";
import { createAdminClient } from "@/lib/supabase/server";
import { parseRosterCsv, type RosterEntry } from "@/lib/roster-csv";

export const dynamic = "force-dynamic";

/** One paste shouldn't be able to enqueue an unbounded mail-out. */
const MAX_ENTRIES = 5000;

async function competitionInOrg(compId: string, orgId: string) {
  const supabase = createAdminClient();
  const { data } = await supabase
    .from("competitions")
    .select("id, org_id, title")
    .eq("id", compId)
    .eq("org_id", orgId)
    .single();
  return data as { id: string; title: string } | null;
}

// GET — the roster, each entry marked with whether that person joined and how far they got
export async function GET(
  _req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> },
) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "viewer")) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }
  if (!await competitionInOrg(compId, orgId)) {
    return NextResponse.json({ error: "Not found" }, { status: 404 });
  }

  const supabase = createAdminClient();
  const { data, error } = await supabase
    .from("competition_roster")
    .select("*")
    .eq("competition_id", compId)
    .order("created_at", { ascending: true });

  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json(data ?? []);
}

// POST — add entries, from a pasted/uploaded CSV (`csv`) or a JSON array (`entries`)
export async function POST(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> },
) {
  const { orgId, compId } = await params;
  const userId = await assertOrgRole(orgId, "editor");
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  if (!await competitionInOrg(compId, orgId)) {
    return NextResponse.json({ error: "Not found" }, { status: 404 });
  }

  const body = await req.json().catch(() => ({}));

  let entries: RosterEntry[] = [];
  let skipped: { line: number; value: string; reason: string }[] = [];
  let duplicates = 0;

  if (typeof body.csv === "string") {
    const parsed = parseRosterCsv(body.csv);
    entries = parsed.entries;
    skipped = parsed.skipped;
    duplicates = parsed.duplicates;
  } else if (Array.isArray(body.entries)) {
    const parsed = parseRosterCsv(
      body.entries
        .map((e: RosterEntry) => [e.email, e.full_name ?? "", e.external_id ?? ""].join(","))
        .join("\n"),
    );
    entries = parsed.entries;
    skipped = parsed.skipped;
    duplicates = parsed.duplicates;
  } else {
    return NextResponse.json(
      { error: "Provide a `csv` string or an `entries` array." },
      { status: 400 },
    );
  }

  if (entries.length === 0) {
    return NextResponse.json(
      {
        error: skipped.length > 0
          ? "No valid email addresses found in that list."
          : "That list was empty.",
        skipped,
      },
      { status: 422 },
    );
  }

  if (entries.length > MAX_ENTRIES) {
    return NextResponse.json(
      { error: `That's ${entries.length} entries — please upload at most ${MAX_ENTRIES} at a time.` },
      { status: 422 },
    );
  }

  const supabase = createAdminClient();

  // ignoreDuplicates keeps a re-upload of the same class list additive: a
  // student already on the roster is left exactly as they are, invite stamp
  // included, so nobody is mailed twice for being listed twice.
  const { data, error } = await supabase
    .from("competition_roster")
    .upsert(
      entries.map((entry) => ({
        competition_id: compId,
        email: entry.email,
        full_name: entry.full_name,
        external_id: entry.external_id,
        added_by: userId,
      })),
      { onConflict: "competition_id,email", ignoreDuplicates: true },
    )
    .select("id");

  if (error) return NextResponse.json({ error: error.message }, { status: 500 });

  const { count } = await supabase
    .from("competition_roster")
    .select("id", { count: "exact", head: true })
    .eq("competition_id", compId);

  return NextResponse.json({
    added: (data ?? []).length,
    already_present: entries.length - (data ?? []).length,
    duplicates_in_upload: duplicates,
    skipped,
    roster_size: count ?? 0,
  }, { status: 201 });
}

// DELETE — remove one entry (?entryId=) or clear the whole roster (?all=1)
export async function DELETE(
  req: NextRequest,
  { params }: { params: Promise<{ orgId: string; compId: string }> },
) {
  const { orgId, compId } = await params;
  if (!await assertOrgRole(orgId, "editor")) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }
  if (!await competitionInOrg(compId, orgId)) {
    return NextResponse.json({ error: "Not found" }, { status: 404 });
  }

  const entryId = req.nextUrl.searchParams.get("entryId");
  const all = req.nextUrl.searchParams.get("all") === "1";

  if (!entryId && !all) {
    return NextResponse.json({ error: "Provide entryId, or all=1 to clear." }, { status: 400 });
  }

  const supabase = createAdminClient();
  // Scoped by competition_id either way, so an entry id from another
  // competition can't be deleted through this org's route.
  let query = supabase.from("competition_roster").delete().eq("competition_id", compId);
  if (entryId) query = query.eq("id", entryId);

  const { error } = await query;
  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json({ ok: true });
}
