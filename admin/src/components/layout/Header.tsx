"use client";

import { Bell, Menu } from "lucide-react";
import { usePathname } from "next/navigation";

const pageTitles: Record<string, { title: string; subtitle: string }> = {
  "/dashboard": {
    title: "Overview",
    subtitle: "Welcome back — here's what's happening on ExamSaver",
  },
  "/dashboard/users": {
    title: "User Management",
    subtitle: "View, manage, and moderate registered users",
  },
  "/dashboard/moderation": {
    title: "Content Moderation",
    subtitle: "Review and manage uploaded documents",
  },
  "/dashboard/analytics": {
    title: "Analytics",
    subtitle: "Usage trends and platform metrics",
  },
  "/dashboard/ai-logs": {
    title: "AI Activity Logs",
    subtitle: "OpenAI API calls, token usage, and cost tracking",
  },
  "/dashboard/notifications": {
    title: "Push Notifications",
    subtitle: "Preview audience size and send admin broadcasts",
  },
};

interface Props {
  onMenuClick: () => void;
}

export default function Header({ onMenuClick }: Props) {
  const pathname = usePathname();
  const page = pageTitles[pathname] ?? { title: "ExamSaver Admin", subtitle: "" };

  return (
    <header className="sticky top-0 z-30 bg-white/90 backdrop-blur-md border-b border-gray-100 px-4 sm:px-6 lg:px-8 py-3 flex items-center gap-3">
      {/* Hamburger — mobile only */}
      <button
        onClick={onMenuClick}
        className="lg:hidden w-9 h-9 flex items-center justify-center rounded-xl hover:bg-gray-100 transition-colors flex-shrink-0"
        aria-label="Open menu"
      >
        <Menu className="w-5 h-5 text-gray-600" />
      </button>

      {/* Page title */}
      <div className="flex-1 min-w-0">
        <h1 className="text-base sm:text-lg font-bold text-gray-900 leading-tight truncate">
          {page.title}
        </h1>
        {page.subtitle && (
          <p className="text-xs text-gray-400 mt-0.5 hidden sm:block truncate">
            {page.subtitle}
          </p>
        )}
      </div>

      {/* Actions */}
      <div className="flex items-center gap-2 flex-shrink-0">
        {/* Notifications */}
        <button className="relative w-9 h-9 flex items-center justify-center rounded-xl hover:bg-gray-100 transition-colors">
          <Bell className="w-5 h-5 text-gray-600" />
          <span className="absolute top-1.5 right-1.5 w-2 h-2 rounded-full bg-accent border-2 border-white" />
        </button>

        {/* Avatar */}
        <div className="w-9 h-9 rounded-xl bg-primary flex items-center justify-center">
          <span className="text-white text-sm font-bold">A</span>
        </div>
      </div>
    </header>
  );
}
