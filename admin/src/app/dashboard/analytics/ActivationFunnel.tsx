"use client";

import { useState } from "react";
import StatCard from "@/components/ui/StatCard";
import { Users, Zap, Flame, BellRing } from "lucide-react";
import { formatNumber } from "@/lib/utils";

/** Shape returned by the admin_activation_funnel RPC (migration 113). */
export interface FunnelData {
  days: number;
  steps: Record<string, number>;
  first_run_choices: Record<string, number>;
  push_answers: Record<string, number>;
  signups: number;
  activated: number;
  with_streak: number;
  with_push_token: number;
}

// Funnel stages are ordinal, so each phase takes one step of a single indigo
// ramp — later phases darker. Validated (lightness band, chroma, CVD and
// normal-vision separation) against the white card surface; the lightest step
// sits under 3:1 contrast, which is why every bar carries a visible value label.
const PHASES: {
  name: string;
  color: string;
  steps: { event: string; label: string }[];
}[] = [
  {
    name: "Onboarding",
    color: "#9DA2EE",
    steps: [
      { event: "onboarding_started", label: "Started onboarding" },
      { event: "goal_selected", label: "Picked a goal" },
      { event: "subjects_selected", label: "Picked subjects" },
    ],
  },
  {
    name: "Account",
    color: "#6A70CA",
    steps: [
      { event: "signup_submitted", label: "Submitted signup" },
      { event: "account_ready", label: "Account ready" },
    ],
  },
  {
    name: "First session",
    color: "#3C41A6",
    steps: [
      { event: "first_run_viewed", label: "Saw first-run screen" },
      { event: "first_quiz_generated", label: "Generated first quiz" },
      { event: "quiz_completed", label: "Finished a quiz" },
    ],
  },
];

const CHOICE_LABELS: Record<string, string> = {
  topic_quiz: "Took the topic quiz",
  upload: "Went to upload",
  skip: "Skipped",
};

const PUSH_LABELS: Record<string, string> = {
  granted: "Allowed",
  denied: "Blocked",
  not_now: "Not now",
};

// Nominal breakdowns (choices, push answers) are one series each — one hue.
const SINGLE_SERIES = "#3C41A6";

function pct(part: number, whole: number): string {
  if (whole <= 0) return "–";
  return `${Math.round((part / whole) * 100)}%`;
}

interface BarRowProps {
  label: string;
  value: number;
  total: number;
  color: string;
  /** Extra line for the hover tooltip, e.g. conversion from the step before. */
  detail?: string;
}

function BarRow({ label, value, total, color, detail }: BarRowProps) {
  const [hover, setHover] = useState(false);
  const width = total > 0 ? Math.max((value / total) * 100, value > 0 ? 1 : 0) : 0;

  return (
    // Phones: label and value share a line with the bar full-width beneath —
    // side by side, the two text columns leave the bar a few pixels. From sm
    // up, `sm:contents` dissolves the text row so all three sit on one line.
    <li
      className={`relative rounded-lg px-2 py-1.5 transition-colors sm:grid sm:grid-cols-[11rem_1fr_5.5rem] sm:items-center sm:gap-3 ${
        hover ? "bg-gray-50" : ""
      }`}
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => setHover(false)}
      aria-label={`${label}: ${value} (${pct(value, total)})${detail ? `, ${detail}` : ""}`}
    >
      <div className="flex items-baseline justify-between gap-2 sm:contents">
        <span className="text-sm text-gray-600 truncate sm:order-1">{label}</span>
        <span className="shrink-0 text-sm tabular-nums text-gray-900 font-medium sm:order-3 sm:text-right">
          {formatNumber(value)}{" "}
          <span className="text-gray-500 font-normal">· {pct(value, total)}</span>
        </span>
      </div>
      {/* Track is invisible: the bar grows from a single left baseline. */}
      <div className="mt-1 min-w-0 sm:mt-0 sm:order-2">
        <div
          className="h-5 rounded-r-[4px]"
          style={{ width: `${width}%`, backgroundColor: color }}
        />
      </div>
      {hover && (
        <div
          role="tooltip"
          className="pointer-events-none absolute left-1/2 -top-2 -translate-x-1/2 -translate-y-full z-10 whitespace-nowrap rounded-xl border border-gray-200 bg-white px-3 py-2 text-xs shadow-sm"
        >
          <p className="font-medium text-gray-900">{label}</p>
          <p className="text-gray-600 tabular-nums">
            {formatNumber(value)} of {formatNumber(total)} ({pct(value, total)})
          </p>
          {detail && <p className="text-gray-500">{detail}</p>}
        </div>
      )}
    </li>
  );
}

function Breakdown({
  title,
  counts,
  labels,
  empty,
}: {
  title: string;
  counts: Record<string, number>;
  labels: Record<string, string>;
  empty: string;
}) {
  const entries = Object.keys(labels).map((key) => [key, counts[key] ?? 0] as const);
  const total = entries.reduce((sum, [, n]) => sum + n, 0);

  return (
    <div className="card">
      <h3 className="font-semibold text-gray-900 mb-1">{title}</h3>
      <p className="text-xs text-gray-500 mb-4">Share of installs that answered</p>
      {total === 0 ? (
        <p className="text-sm text-gray-400 py-6 text-center">{empty}</p>
      ) : (
        <ul className="space-y-1">
          {entries.map(([key, n]) => (
            <BarRow key={key} label={labels[key]} value={n} total={total} color={SINGLE_SERIES} />
          ))}
        </ul>
      )}
    </div>
  );
}

export default function ActivationFunnel({ data }: { data: FunnelData | null }) {
  if (!data) {
    return (
      <div className="card">
        <h2 className="font-semibold text-gray-900 mb-2">Activation funnel</h2>
        <p className="text-sm text-gray-500">
          Funnel data is unavailable. Apply migration <code>113_activation_funnel.sql</code>{" "}
          to create the events table and the <code>admin_activation_funnel</code> function.
        </p>
      </div>
    );
  }

  const cohort = data.steps.onboarding_started ?? 0;
  const orderedSteps = PHASES.flatMap((phase) =>
    phase.steps.map((step) => ({ ...step, color: phase.color }))
  );

  return (
    <div className="space-y-5">
      {/* Headline numbers for the signup window — these come from profiles and
          device_tokens, so they cover every signup, tracked or not. Each tile's
          value is the share of those signups; the count sits in its title. */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3 sm:gap-5">
        <StatCard
          title={`Signups (${data.days}d)`}
          value={formatNumber(data.signups)}
          icon={Users}
        />
        <StatCard
          title={`Earned XP · ${formatNumber(data.activated)}`}
          value={pct(data.activated, data.signups)}
          icon={Zap}
          iconColor="text-amber-600"
          iconBg="bg-amber-50"
        />
        <StatCard
          title={`On a streak · ${formatNumber(data.with_streak)}`}
          value={pct(data.with_streak, data.signups)}
          icon={Flame}
          iconColor="text-orange-600"
          iconBg="bg-orange-50"
        />
        <StatCard
          title={`Push token · ${formatNumber(data.with_push_token)}`}
          value={pct(data.with_push_token, data.signups)}
          icon={BellRing}
          iconColor="text-emerald-600"
          iconBg="bg-emerald-50"
        />
      </div>

      <div className="card">
        <div className="flex flex-wrap items-baseline justify-between gap-2 mb-1">
          <h2 className="font-semibold text-gray-900">Activation funnel</h2>
          <div className="flex flex-wrap gap-4 text-xs text-gray-500" aria-label="Phases">
            {PHASES.map((phase) => (
              <span key={phase.name} className="inline-flex items-center gap-1.5">
                <span
                  className="inline-block w-2.5 h-2.5 rounded-sm"
                  style={{ backgroundColor: phase.color }}
                />
                {phase.name}
              </span>
            ))}
          </div>
        </div>
        <p className="text-xs text-gray-500 mb-5">
          Installs that started onboarding in the last {data.days} days, and how far each got.
          Percentages are of that starting group; hover a step for its conversion from the one
          before.
        </p>

        {cohort === 0 ? (
          <p className="text-sm text-gray-400 py-10 text-center">
            No tracked onboarding yet — steps appear once users are on the app release with funnel
            tracking.
          </p>
        ) : (
          <ul className="space-y-1">
            {orderedSteps.map((step, i) => {
              const value = data.steps[step.event] ?? 0;
              const prev = i > 0 ? data.steps[orderedSteps[i - 1].event] ?? 0 : null;
              return (
                <BarRow
                  key={step.event}
                  label={step.label}
                  value={value}
                  total={cohort}
                  color={step.color}
                  detail={
                    prev === null
                      ? undefined
                      : `${pct(value, prev)} of "${orderedSteps[i - 1].label}"`
                  }
                />
              );
            })}
          </ul>
        )}
      </div>

      <div className="grid grid-cols-1 xl:grid-cols-2 gap-5">
        <Breakdown
          title="First-run choice"
          counts={data.first_run_choices}
          labels={CHOICE_LABELS}
          empty="No first-run choices recorded yet"
        />
        <Breakdown
          title="Reminder prompt answers"
          counts={data.push_answers}
          labels={PUSH_LABELS}
          empty="No reminder prompts answered yet"
        />
      </div>
      <p className="text-xs text-gray-400">
        Push-token coverage counts devices registered for push. Before this release the mobile app
        registered a token even when the OS had not granted permission, so older signups may
        overstate who can actually receive a notification.
      </p>
    </div>
  );
}
