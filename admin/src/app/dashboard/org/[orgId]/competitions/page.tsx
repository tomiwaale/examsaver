import Link from "next/link";
import { createAdminClient } from "@/lib/supabase/server";
import { Plus, Trophy, Clock, Users } from "lucide-react";
import Badge from "@/components/ui/Badge";
import EmptyState from "@/components/ui/EmptyState";
import type { Competition, CompetitionStatus } from "@/types/database";

const STATUS_META: Record<CompetitionStatus, { label: string; variant: "default" | "info" | "success" | "warning" | "danger" | "purple" }> = {
  draft:      { label: "Draft",      variant: "default" },
  published:  { label: "Published",  variant: "info" },
  live:       { label: "Live",       variant: "success" },
  ended:      { label: "Ended",      variant: "purple" },
  cancelled:  { label: "Cancelled",  variant: "danger" },
};

function formatDuration(seconds: number) {
  const m = Math.floor(seconds / 60);
  if (m < 60) return `${m} min`;
  return `${Math.floor(m / 60)}h ${m % 60 > 0 ? `${m % 60}m` : ""}`.trim();
}

export default async function CompetitionsPage({
  params,
}: {
  params: Promise<{ orgId: string }>;
}) {
  const { orgId } = await params;
  const supabase = createAdminClient();

  const { data } = await supabase
    .from("competition_summary")
    .select("*")
    .eq("org_id", orgId)
    .order("created_at", { ascending: false });

  const competitions = (data ?? []) as (Competition & { question_count: number })[];
  const live = competitions.filter((c) => c.status === "live").length;
  const published = competitions.filter((c) => c.status === "published").length;

  return (
    <div className="space-y-6">
      {/* Header */}
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-2xl font-bold text-gray-900">Competitions</h1>
          <p className="text-sm text-gray-500 mt-1">Create and manage quiz events for your members</p>
        </div>
        <Link
          href={`/dashboard/org/${orgId}/competitions/new`}
          className="inline-flex items-center gap-2 bg-primary text-white px-4 py-2.5 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors"
        >
          <Plus className="w-4 h-4" />
          New Competition
        </Link>
      </div>

      {/* Stats row */}
      <div className="grid grid-cols-3 gap-4">
        {[
          { label: "Total",     value: competitions.length },
          { label: "Live now",  value: live },
          { label: "Published", value: published },
        ].map((s) => (
          <div key={s.label} className="card p-4">
            <p className="text-2xl font-bold text-gray-900">{s.value}</p>
            <p className="text-sm text-gray-500 mt-0.5">{s.label}</p>
          </div>
        ))}
      </div>

      {/* List */}
      <div className="card overflow-hidden">
        {competitions.length === 0 ? (
          <EmptyState
            icon={Trophy}
            title="No competitions yet"
            description="Create your first competition to start hosting quiz events."
          />
        ) : (
          <div className="divide-y divide-gray-50">
            {competitions.map((comp) => {
              const meta = STATUS_META[comp.status];
              return (
                <div key={comp.id} className="flex items-center gap-4 px-6 py-4 hover:bg-gray-50 transition-colors">
                  {/* Icon */}
                  <div className="w-10 h-10 bg-primary/10 rounded-xl flex items-center justify-center flex-shrink-0">
                    <Trophy className="w-5 h-5 text-primary" />
                  </div>

                  {/* Title + meta */}
                  <div className="flex-1 min-w-0">
                    <p className="font-semibold text-gray-900 truncate">{comp.title}</p>
                    <div className="flex items-center gap-3 mt-0.5 text-xs text-gray-400">
                      <span className="flex items-center gap-1">
                        <Clock className="w-3 h-3" />
                        {formatDuration(comp.duration_seconds)}
                      </span>
                      <span className="flex items-center gap-1">
                        <Trophy className="w-3 h-3" />
                        {comp.question_count} Q
                      </span>
                      {comp.max_participants && (
                        <span className="flex items-center gap-1">
                          <Users className="w-3 h-3" />
                          max {comp.max_participants}
                        </span>
                      )}
                      {comp.starts_at && (
                        <span>
                          {new Date(comp.starts_at).toLocaleDateString("en-GB", {
                            day: "numeric", month: "short", year: "numeric",
                            hour: "2-digit", minute: "2-digit",
                          })}
                        </span>
                      )}
                    </div>
                  </div>

                  {/* Invite code */}
                  {comp.invite_code && comp.visibility === "invite_only" && (
                    <code className="hidden sm:block text-xs bg-gray-100 text-gray-700 px-2 py-1 rounded-lg font-mono">
                      {comp.invite_code}
                    </code>
                  )}

                  {/* Status */}
                  <Badge variant={meta.variant}>{meta.label}</Badge>

                  {/* Action */}
                  <Link
                    href={`/dashboard/org/${orgId}/competitions/${comp.id}`}
                    className="text-primary text-sm font-medium hover:underline flex-shrink-0"
                  >
                    {comp.status === "draft" ? "Edit" : "View"}
                  </Link>
                </div>
              );
            })}
          </div>
        )}
      </div>
    </div>
  );
}
