"use client";

import { Clock, Timer } from "lucide-react";
import { cn } from "@/lib/utils";

const WHOLE_QUIZ_OPTIONS = [
  { label: "5 min", value: 300 },
  { label: "10 min", value: 600 },
  { label: "15 min", value: 900 },
  { label: "30 min", value: 1800 },
  { label: "45 min", value: 2700 },
  { label: "1 hour", value: 3600 },
];

const PER_QUESTION_OPTIONS = [10, 15, 20, 30, 45, 60, 90, 120];

export function formatTotal(seconds: number): string {
  if (seconds < 60) return `${seconds} sec`;
  const minutes = Math.floor(seconds / 60);
  const rest = seconds % 60;
  if (minutes < 60) return rest ? `${minutes} min ${rest} sec` : `${minutes} min`;
  const hours = Math.floor(minutes / 60);
  const mins = minutes % 60;
  return mins ? `${hours}h ${mins}m` : `${hours} hour${hours === 1 ? "" : "s"}`;
}

interface Props {
  /** null = one budget for the whole quiz; a number = per-question countdown. */
  secondsPerQuestion: number | null;
  durationSeconds: number;
  questionCount: number;
  disabled?: boolean;
  onChange: (next: { seconds_per_question: number | null; duration_seconds: number }) => void;
}

/**
 * Timing setup, shared by the create form and the editor.
 *
 * The two modes are genuinely different rules, not two ways of typing the same
 * number, so they're presented as a choice rather than a units toggle. In
 * per-question mode the total is derived (the database recomputes it on every
 * save and whenever a question is added or removed), so it's shown as a result
 * rather than offered as an input.
 */
export default function TimingControl({
  secondsPerQuestion,
  durationSeconds,
  questionCount,
  disabled,
  onChange,
}: Props) {
  const perQuestion = secondsPerQuestion !== null;
  const derivedTotal = secondsPerQuestion !== null && questionCount > 0
    ? secondsPerQuestion * questionCount
    : null;

  return (
    <div className="space-y-3">
      <label className="block text-sm font-medium text-gray-700 flex items-center gap-1.5">
        <Clock className="w-4 h-4 text-gray-400" /> Timing
      </label>

      {/* Mode */}
      <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
        <button
          type="button"
          disabled={disabled}
          onClick={() => onChange({ seconds_per_question: null, duration_seconds: durationSeconds })}
          className={cn(
            "text-left px-4 py-3 rounded-xl border transition-all disabled:opacity-50",
            !perQuestion ? "border-primary bg-primary/5 ring-1 ring-primary/20" : "border-gray-200 hover:border-primary/40",
          )}
        >
          <span className={cn("block text-sm font-semibold", !perQuestion ? "text-primary" : "text-gray-700")}>
            One timer for the whole quiz
          </span>
          <span className="block text-xs text-gray-500 mt-0.5">
            Students budget their own time across every question.
          </span>
        </button>

        <button
          type="button"
          disabled={disabled}
          onClick={() =>
            onChange({
              seconds_per_question: secondsPerQuestion ?? 45,
              duration_seconds: (secondsPerQuestion ?? 45) * Math.max(1, questionCount),
            })
          }
          className={cn(
            "text-left px-4 py-3 rounded-xl border transition-all disabled:opacity-50",
            perQuestion ? "border-primary bg-primary/5 ring-1 ring-primary/20" : "border-gray-200 hover:border-primary/40",
          )}
        >
          <span className={cn("block text-sm font-semibold", perQuestion ? "text-primary" : "text-gray-700")}>
            A timer on each question
          </span>
          <span className="block text-xs text-gray-500 mt-0.5">
            Same time for everyone, question by question. Time not used is lost.
          </span>
        </button>
      </div>

      {/* Whole-quiz presets */}
      {!perQuestion && (
        <div className="grid grid-cols-3 sm:grid-cols-6 gap-2">
          {WHOLE_QUIZ_OPTIONS.map((opt) => (
            <button
              key={opt.value}
              type="button"
              disabled={disabled}
              onClick={() => onChange({ seconds_per_question: null, duration_seconds: opt.value })}
              className={cn(
                "px-3 py-2 rounded-xl text-sm font-medium border transition-all disabled:opacity-50",
                durationSeconds === opt.value
                  ? "bg-primary text-white border-primary"
                  : "border-gray-200 text-gray-600 hover:border-primary/40",
              )}
            >
              {opt.label}
            </button>
          ))}
        </div>
      )}

      {/* Per-question presets + derived total */}
      {perQuestion && (
        <div className="space-y-3">
          <div className="grid grid-cols-4 sm:grid-cols-8 gap-2">
            {PER_QUESTION_OPTIONS.map((value) => (
              <button
                key={value}
                type="button"
                disabled={disabled}
                onClick={() =>
                  onChange({
                    seconds_per_question: value,
                    duration_seconds: value * Math.max(1, questionCount),
                  })
                }
                className={cn(
                  "px-2 py-2 rounded-xl text-sm font-medium border transition-all disabled:opacity-50",
                  secondsPerQuestion === value
                    ? "bg-primary text-white border-primary"
                    : "border-gray-200 text-gray-600 hover:border-primary/40",
                )}
              >
                {value}s
              </button>
            ))}
          </div>

          <div className="flex flex-wrap items-center gap-3">
            <div className="flex items-center gap-2">
              <span className="text-xs text-gray-500">Custom</span>
              <input
                type="number"
                min={5}
                max={600}
                value={secondsPerQuestion ?? 45}
                disabled={disabled}
                onChange={(e) => {
                  const raw = Number(e.target.value);
                  if (!Number.isFinite(raw)) return;
                  const value = Math.min(600, Math.max(5, Math.round(raw)));
                  onChange({
                    seconds_per_question: value,
                    duration_seconds: value * Math.max(1, questionCount),
                  });
                }}
                className="w-20 border border-gray-200 rounded-lg px-2 py-1.5 text-sm focus:outline-none focus:ring-2 focus:ring-primary/30 disabled:bg-gray-50"
              />
              <span className="text-xs text-gray-500">seconds</span>
            </div>

            <div className="flex items-center gap-2 text-sm bg-gray-50 rounded-xl px-3 py-2">
              <Timer className="w-4 h-4 text-primary flex-shrink-0" />
              {questionCount > 0 ? (
                <span className="text-gray-700">
                  <strong className="text-gray-900">{questionCount}</strong> questions ×{" "}
                  <strong className="text-gray-900">{secondsPerQuestion}s</strong> ={" "}
                  <strong className="text-primary">
                    {formatTotal(derivedTotal ?? durationSeconds)}
                  </strong>
                </span>
              ) : (
                <span className="text-gray-500">
                  Total is set once you add questions — {secondsPerQuestion}s each.
                </span>
              )}
            </div>
          </div>

          <p className="text-xs text-gray-400">
            A question that runs out of time is forfeited and the next one starts
            fresh, so one bad moment on the network costs a single question rather
            than the rest of the paper. Students get a couple of seconds&apos; grace
            on each to cover the round trip.
          </p>
        </div>
      )}
    </div>
  );
}
