"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { ArrowLeft, ListChecks, Users, Radio, BarChart3 } from "lucide-react";
import Badge from "@/components/ui/Badge";
import { cn } from "@/lib/utils";
import type { CompetitionStatus } from "@/types/database";

export const STATUS_META: Record<
  CompetitionStatus,
  { label: string; variant: "default" | "info" | "success" | "warning" | "danger" | "purple" }
> = {
  draft: { label: "Draft", variant: "default" },
  published: { label: "Published", variant: "info" },
  live: { label: "Live", variant: "success" },
  ended: { label: "Ended", variant: "purple" },
  cancelled: { label: "Cancelled", variant: "danger" },
};

interface Props {
  orgId: string;
  compId: string;
  title: string;
  status: CompetitionStatus;
  subtitle?: string;
}

/**
 * Header + section tabs shared by every page of one competition.
 *
 * Setup lives at the competition root and keeps its own inner tabs; the three
 * pages added here are siblings rather than more inner tabs, so a live monitor
 * can be left open on a screen without holding the whole editor in memory.
 */
export default function CompetitionNav({ orgId, compId, title, status, subtitle }: Props) {
  const pathname = usePathname();
  const base = `/dashboard/org/${orgId}/competitions/${compId}`;
  const meta = STATUS_META[status];

  const tabs = [
    { href: base, label: "Setup", icon: ListChecks, exact: true },
    { href: `${base}/roster`, label: "Roster", icon: Users },
    { href: `${base}/live`, label: "Live monitor", icon: Radio, live: status === "live" },
    { href: `${base}/results`, label: "Results", icon: BarChart3 },
  ];

  return (
    <div className="space-y-4">
      <div className="flex items-center gap-3">
        <Link
          href={`/dashboard/org/${orgId}/competitions`}
          className="w-9 h-9 rounded-xl bg-white border border-gray-200 flex items-center justify-center hover:bg-gray-50 transition-colors flex-shrink-0"
          aria-label="Back to competitions"
        >
          <ArrowLeft className="w-4 h-4 text-gray-600" />
        </Link>
        <div className="flex-1 min-w-0">
          <div className="flex items-center gap-2 flex-wrap">
            <h1 className="text-xl font-bold text-gray-900 truncate">{title}</h1>
            <Badge variant={meta.variant}>{meta.label}</Badge>
          </div>
          {subtitle && <p className="text-xs text-gray-400 mt-0.5">{subtitle}</p>}
        </div>
      </div>

      <div className="flex gap-1 border-b border-gray-100 overflow-x-auto">
        {tabs.map(({ href, label, icon: Icon, exact, live }) => {
          const active = exact ? pathname === href : pathname.startsWith(href);
          return (
            <Link
              key={href}
              href={href}
              className={cn(
                "flex items-center gap-2 px-4 py-2.5 text-sm font-medium border-b-2 transition-all -mb-px whitespace-nowrap",
                active
                  ? "border-primary text-primary"
                  : "border-transparent text-gray-500 hover:text-gray-800",
              )}
            >
              <Icon className="w-4 h-4" />
              {label}
              {live && (
                <span className="relative flex h-2 w-2">
                  <span className="animate-ping absolute inline-flex h-full w-full rounded-full bg-success opacity-75" />
                  <span className="relative inline-flex rounded-full h-2 w-2 bg-success" />
                </span>
              )}
            </Link>
          );
        })}
      </div>
    </div>
  );
}
