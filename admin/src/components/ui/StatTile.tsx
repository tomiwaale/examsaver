import { cn } from "@/lib/utils";
import type { LucideIcon } from "lucide-react";

interface StatTileProps {
  label: string;
  value: string | number;
  hint?: string;
  icon?: LucideIcon;
  tone?: "default" | "success" | "warning" | "danger" | "info" | "purple";
  className?: string;
}

const TONES: Record<NonNullable<StatTileProps["tone"]>, { bg: string; fg: string }> = {
  default: { bg: "bg-gray-100", fg: "text-gray-500" },
  success: { bg: "bg-green-100", fg: "text-green-600" },
  warning: { bg: "bg-amber-100", fg: "text-amber-600" },
  danger: { bg: "bg-red-100", fg: "text-red-600" },
  info: { bg: "bg-blue-100", fg: "text-blue-600" },
  purple: { bg: "bg-purple-100", fg: "text-purple-600" },
};

/**
 * Compact metric tile — the denser sibling of StatCard, for the rows of six
 * to eight numbers on the results and live-monitor pages where StatCard's
 * padding would push everything below the fold.
 */
export default function StatTile({
  label,
  value,
  hint,
  icon: Icon,
  tone = "default",
  className,
}: StatTileProps) {
  const toneStyle = TONES[tone];

  return (
    <div className={cn("card p-4", className)}>
      <div className="flex items-center gap-2 mb-2">
        {Icon && (
          <div className={cn("w-7 h-7 rounded-lg flex items-center justify-center flex-shrink-0", toneStyle.bg)}>
            <Icon className={cn("w-3.5 h-3.5", toneStyle.fg)} />
          </div>
        )}
        <span className="text-xs font-medium text-gray-500 truncate">{label}</span>
      </div>
      <p className="text-2xl font-bold text-gray-900 leading-none">{value}</p>
      {hint && <p className="text-xs text-gray-400 mt-1.5 truncate">{hint}</p>}
    </div>
  );
}
