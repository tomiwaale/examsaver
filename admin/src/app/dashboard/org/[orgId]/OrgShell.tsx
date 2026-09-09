"use client";

import { useState } from "react";
import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { cn } from "@/lib/utils";
import {
  LayoutDashboard,
  Users,
  Trophy,
  BarChart3,
  Settings,
  LogOut,
  BookOpen,
  X,
  Menu,
  Building2,
} from "lucide-react";
import { createClient } from "@/lib/supabase/client";
import type { Organization, OrgMemberRole } from "@/types/database";

interface Props {
  org: Organization;
  memberRole: OrgMemberRole | null;
  children: React.ReactNode;
}

export default function OrgShell({ org, memberRole, children }: Props) {
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const pathname = usePathname();
  const router = useRouter();
  const base = `/dashboard/org/${org.id}`;

  const navItems = [
    { label: "Overview",     href: base,                  icon: LayoutDashboard, exact: true },
    { label: "Competitions", href: `${base}/competitions`, icon: Trophy },
    { label: "Results",      href: `${base}/results`,      icon: BarChart3 },
    { label: "Members",      href: `${base}/members`,      icon: Users },
    ...(memberRole === "owner" ? [
      { label: "Settings", href: `${base}/settings`, icon: Settings },
    ] : []),
  ];

  function isActive(item: (typeof navItems)[0]) {
    if (item.exact) return pathname === item.href;
    return pathname.startsWith(item.href);
  }

  async function handleSignOut() {
    const supabase = createClient();
    await supabase.auth.signOut();
    router.replace("/login");
    router.refresh();
  }

  const sidebarContent = (
    <div className="flex flex-col h-full">
      {/* Brand */}
      <div className="flex items-center justify-between px-6 py-5 border-b border-white/10">
        <div className="flex items-center gap-3 min-w-0">
          {org.logo_url ? (
            // eslint-disable-next-line @next/next/no-img-element
            <img
              src={org.logo_url}
              alt={org.name}
              className="w-9 h-9 rounded-xl object-cover flex-shrink-0"
            />
          ) : (
            <div className="w-9 h-9 bg-accent rounded-xl flex items-center justify-center flex-shrink-0">
              <BookOpen className="w-5 h-5 text-primary" />
            </div>
          )}
          <div className="min-w-0">
            <span className="block text-white font-bold text-base leading-none truncate">{org.name}</span>
            <span className="block text-white/50 text-xs mt-0.5">via ExamSaver</span>
          </div>
        </div>
        {sidebarOpen && (
          <button
            onClick={() => setSidebarOpen(false)}
            className="lg:hidden w-8 h-8 flex items-center justify-center rounded-lg text-white/60 hover:text-white hover:bg-white/10 transition-all"
          >
            <X className="w-5 h-5" />
          </button>
        )}
      </div>

      {/* Nav */}
      <nav className="flex-1 px-3 py-4 space-y-1 overflow-y-auto">
        {navItems.map((item) => {
          const Icon = item.icon;
          const active = isActive(item);
          return (
            <Link
              key={item.href}
              href={item.href}
              onClick={() => setSidebarOpen(false)}
              className={cn(
                "flex items-center gap-3 px-3 py-2.5 rounded-xl text-sm font-medium transition-all",
                active
                  ? "bg-white/15 text-white"
                  : "text-white/60 hover:text-white hover:bg-white/10"
              )}
            >
              <Icon className={cn("w-5 h-5 flex-shrink-0", active ? "text-accent" : "")} />
              {item.label}
              {active && <span className="ml-auto w-1.5 h-1.5 rounded-full bg-accent" />}
            </Link>
          );
        })}
      </nav>

      {/* Org badge */}
      <div className="px-4 py-3 mx-3 mb-2 rounded-xl bg-white/5 flex items-center gap-2">
        <Building2 className="w-4 h-4 text-white/40 flex-shrink-0" />
        <div className="min-w-0">
          <p className="text-xs text-white/50 truncate">{memberRole ?? "member"} · {org.slug}</p>
        </div>
      </div>

      {/* Sign out */}
      <div className="px-3 py-4 border-t border-white/10">
        <button
          onClick={handleSignOut}
          className="flex items-center gap-3 w-full px-3 py-2.5 rounded-xl text-white/60 hover:text-white hover:bg-white/10 transition-all text-sm font-medium"
        >
          <LogOut className="w-5 h-5" />
          Sign Out
        </button>
      </div>
    </div>
  );

  return (
    <div className="flex min-h-screen bg-surface">
      {/* Desktop sidebar */}
      <aside data-shell="sidebar" className="hidden lg:flex fixed left-0 top-0 h-full w-[260px] bg-primary flex-col z-50">
        {sidebarContent}
      </aside>

      {/* Mobile drawer */}
      <>
        <div
          data-shell="backdrop"
          className={cn(
            "lg:hidden fixed inset-0 bg-black/50 backdrop-blur-sm z-40 transition-opacity duration-300",
            sidebarOpen ? "opacity-100 pointer-events-auto" : "opacity-0 pointer-events-none"
          )}
          onClick={() => setSidebarOpen(false)}
        />
        <aside
          data-shell="sidebar"
          className={cn(
            "lg:hidden fixed left-0 top-0 h-full w-[280px] bg-primary flex flex-col z-50 transition-transform duration-300 ease-in-out",
            sidebarOpen ? "translate-x-0" : "-translate-x-full"
          )}
        >
          {sidebarContent}
        </aside>
      </>

      {/* Main content */}
      <div data-shell="content" className="flex-1 lg:ml-[260px] flex flex-col min-w-0">
        {/* Top bar */}
        <header data-shell="topbar" className="sticky top-0 z-30 bg-white border-b border-gray-100 px-4 sm:px-6 h-16 flex items-center gap-4">
          <button
            onClick={() => setSidebarOpen(true)}
            className="lg:hidden w-9 h-9 flex items-center justify-center rounded-xl hover:bg-gray-100 transition-colors"
          >
            <Menu className="w-5 h-5 text-gray-600" />
          </button>
          <div className="flex-1" />
          <div className="flex items-center gap-2">
            <span className="text-xs text-gray-400 hidden sm:block">{org.name}</span>
          </div>
        </header>
        <main data-shell="main" className="flex-1 p-4 sm:p-6 lg:p-8">
          {children}
        </main>
      </div>
    </div>
  );
}
