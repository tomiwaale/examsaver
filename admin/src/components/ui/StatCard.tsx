import { cn } from "@/lib/utils";
import { TrendingUp, TrendingDown, Minus } from "lucide-react";
import type { LucideIcon } from "lucide-react";

interface StatCardProps {
  title: string;
  value: string | number;
  change?: number;
  icon: LucideIcon;
  iconColor?: string;
  iconBg?: string;
}

export default function StatCard({
  title,
  value,
  change,
  icon: Icon,
  iconColor = "text-primary",
  iconBg = "bg-primary/10",
}: StatCardProps) {
  const isPositive = change !== undefined && change > 0;
  const isNegative = change !== undefined && change < 0;

  return (
    <div className="card flex items-start justify-between p-4 sm:p-6">
      <div className="min-w-0 flex-1">
        <p className="text-xs sm:text-sm text-gray-500 font-medium truncate">{title}</p>
        <p className="text-2xl sm:text-3xl font-bold text-gray-900 mt-1">{value}</p>
        {change !== undefined && (
          <div
            className={cn(
              "flex items-center gap-1 mt-1.5 text-xs sm:text-sm font-medium",
              isPositive ? "text-success" : isNegative ? "text-danger" : "text-gray-400"
            )}
          >
            {isPositive ? (
              <TrendingUp className="w-3.5 h-3.5" />
            ) : isNegative ? (
              <TrendingDown className="w-3.5 h-3.5" />
            ) : (
              <Minus className="w-3.5 h-3.5" />
            )}
            <span className="hidden sm:inline">{Math.abs(change)}% vs last month</span>
            <span className="sm:hidden">{Math.abs(change)}%</span>
          </div>
        )}
      </div>
      <div className={cn("p-2 sm:p-3 rounded-xl sm:rounded-2xl flex-shrink-0 ml-3", iconBg)}>
        <Icon className={cn("w-5 h-5 sm:w-6 sm:h-6", iconColor)} />
      </div>
    </div>
  );
}
