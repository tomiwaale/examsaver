"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { cn } from "@/lib/utils";
import {
  LayoutDashboard,
  Users,
  Shield,
  BarChart3,
  Zap,
  BellRing,
  LogOut,
  X,
  Activity,
  Building2,
  Tag,
  Mail,
  Sparkles,
  Gift,
  MessageSquare,
  Trophy,
} from "lucide-react";
import { AppIcon } from "@/components/AppIcon";
import { createClient } from "@/lib/supabase/client";

const navItems = [
  { label: "Overview",       href: "/dashboard",                  icon: LayoutDashboard, exact: true },
  { label: "Users",          href: "/dashboard/users",            icon: Users },
  { label: "Organizations",  href: "/dashboard/organizations",    icon: Building2 },
  { label: "Pricing",        href: "/dashboard/pricing",          icon: Tag },
  { label: "Content",        href: "/dashboard/moderation",       icon: Shield },
  { label: "Analytics",      href: "/dashboard/analytics",        icon: BarChart3 },
  { label: "Generation",     href: "/dashboard/generation",       icon: Sparkles },
  { label: "Engagement",     href: "/dashboard/engagement",       icon: Activity },
  { label: "Campaign",       href: "/dashboard/campaign",         icon: Trophy },
  { label: "Referrals",      href: "/dashboard/referrals",        icon: Gift },
  { label: "Feedback",       href: "/dashboard/feedback",         icon: MessageSquare },
  { label: "AI Logs",        href: "/dashboard/ai-logs",          icon: Zap },
  { label: "Notifications",  href: "/dashboard/notifications",    icon: BellRing },
  { label: "Email",          href: "/dashboard/email",            icon: Mail },
];

interface Props {
  open?: boolean;
  onClose?: () => void;
}

export default function Sidebar({ open, onClose }: Props) {
  const pathname = usePathname();
  const router = useRouter();

  async function handleSignOut() {
    const supabase = createClient();
    await supabase.auth.signOut();
    router.replace("/login");
    router.refresh();
  }

  function isActive(item: (typeof navItems)[0]) {
    if (item.exact) return pathname === item.href;
    return pathname.startsWith(item.href);
  }

  const sidebarContent = (
    <div className="flex flex-col h-full">
      {/* Brand */}
      <div className="flex items-center justify-between px-6 py-5 border-b border-white/10">
        <div className="flex items-center gap-3">
          <AppIcon size={36} style={{ borderRadius: 10, boxShadow: "0 4px 12px rgba(31,214,176,.35)", flexShrink: 0 }} />
          <div>
            <span className="text-white font-bold text-lg leading-none">Exam<span style={{ color: "#5cf0d2" }}>Saver</span></span>
            <span className="block text-white/50 text-xs mt-0.5">Admin Portal</span>
          </div>
        </div>
        {/* Close button — mobile only */}
        {onClose && (
          <button
            onClick={onClose}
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
              onClick={onClose}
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
    <>
      {/* Desktop sidebar — always visible on lg+ */}
      <aside className="hidden lg:flex fixed left-0 top-0 h-full w-[260px] bg-primary flex-col z-50">
        {sidebarContent}
      </aside>

      {/* Mobile drawer */}
      <>
        {/* Backdrop */}
        <div
          className={cn(
            "lg:hidden fixed inset-0 bg-black/50 backdrop-blur-sm z-40 transition-opacity duration-300",
            open ? "opacity-100 pointer-events-auto" : "opacity-0 pointer-events-none"
          )}
          onClick={onClose}
        />
        {/* Drawer panel */}
        <aside
          className={cn(
            "lg:hidden fixed left-0 top-0 h-full w-[280px] bg-primary flex flex-col z-50 transition-transform duration-300 ease-in-out",
            open ? "translate-x-0" : "-translate-x-full"
          )}
        >
          {sidebarContent}
        </aside>
      </>
    </>
  );
}
