import { BellRing, Send, Smartphone, Users } from "lucide-react";
import StatCard from "@/components/ui/StatCard";
import { createAdminClient } from "@/lib/supabase/server";
import { formatNumber } from "@/lib/utils";
import NotificationsClient from "./NotificationsClient";

type NotificationPreferences = {
  push_enabled?: boolean;
};

type ProfileRow = {
  id: string;
  display_name: string;
  created_at: string;
  last_seen_at: string | null;
  notification_preferences: NotificationPreferences | null;
};

type DeviceTokenRow = {
  user_id: string;
  platform: "android" | "ios" | "web";
};

async function getNotificationsData() {
  const supabase = createAdminClient() as any;

  const [
    { data: profiles },
    { data: recentUsers },
    { data: tokens },
  ] = await Promise.all([
    supabase
      .from("profiles")
      .select("id, notification_preferences")
      .eq("is_banned", false),
    supabase
      .from("profiles")
      .select("id, display_name, created_at, last_seen_at")
      .eq("is_banned", false)
      .order("created_at", { ascending: false })
      .limit(8),
    supabase
      .from("device_tokens")
      .select("user_id, platform"),
  ]);

  const activeProfiles = (profiles ?? []) as Array<Pick<ProfileRow, "id" | "notification_preferences">>;
  const deviceTokens = (tokens ?? []) as DeviceTokenRow[];
  const activeUserIds = new Set(activeProfiles.map((profile) => profile.id));
  const eligibleTokens = deviceTokens.filter((token) => activeUserIds.has(token.user_id));

  const pushEnabledUsers = activeProfiles.filter(
    (profile) => profile.notification_preferences?.push_enabled !== false
  ).length;

  const platformCounts = eligibleTokens.reduce(
    (acc, token) => {
      acc[token.platform] += 1;
      return acc;
    },
    { android: 0, ios: 0, web: 0 }
  );

  return {
    stats: {
      totalUsers: activeProfiles.length,
      pushEnabledUsers,
      usersWithTokens: new Set(eligibleTokens.map((token) => token.user_id)).size,
      totalTokens: eligibleTokens.length,
      platformCounts,
    },
    recentUsers: ((recentUsers ?? []) as ProfileRow[]).map((user) => ({
      id: user.id,
      displayName: user.display_name ?? "Unnamed user",
      createdAt: user.created_at,
      lastSeenAt: user.last_seen_at,
    })),
  };
}

export default async function NotificationsPage() {
  const data = await getNotificationsData();
  const coverage = data.stats.totalUsers
    ? Math.round((data.stats.usersWithTokens / data.stats.totalUsers) * 100)
    : 0;

  return (
    <div className="space-y-6">
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3 sm:gap-5">
        <StatCard
          title="Active Users"
          value={formatNumber(data.stats.totalUsers)}
          icon={Users}
          iconColor="text-primary"
          iconBg="bg-primary/10"
        />
        <StatCard
          title="Push Enabled"
          value={formatNumber(data.stats.pushEnabledUsers)}
          icon={BellRing}
          iconColor="text-emerald-600"
          iconBg="bg-emerald-50"
        />
        <StatCard
          title="Users With Devices"
          value={formatNumber(data.stats.usersWithTokens)}
          icon={Smartphone}
          iconColor="text-blue-600"
          iconBg="bg-blue-50"
        />
        <StatCard
          title="Registered Tokens"
          value={formatNumber(data.stats.totalTokens)}
          icon={Send}
          iconColor="text-amber-600"
          iconBg="bg-amber-50"
        />
      </div>

      <div className="card bg-gradient-to-br from-primary-950 via-primary to-primary-700 text-white border-0 overflow-hidden">
        <div className="flex flex-col gap-4 lg:flex-row lg:items-end lg:justify-between">
          <div className="max-w-2xl">
            <p className="text-xs uppercase tracking-[0.24em] text-white/60 font-semibold">
              Broadcast Center
            </p>
            <h2 className="text-2xl font-bold mt-2">Send admin push notifications without leaving the dashboard.</h2>
            <p className="text-sm text-white/70 mt-2">
              Preview the reachable audience first, then send a live push with route, image, and custom payload data.
            </p>
          </div>
          <div className="grid grid-cols-2 gap-3 sm:max-w-sm w-full">
            <div className="rounded-2xl bg-white/10 px-4 py-3">
              <p className="text-xs text-white/60">Device coverage</p>
              <p className="text-xl font-bold mt-1">{coverage}%</p>
            </div>
            <div className="rounded-2xl bg-white/10 px-4 py-3">
              <p className="text-xs text-white/60">Android / iOS / Web</p>
              <p className="text-xl font-bold mt-1">
                {data.stats.platformCounts.android} / {data.stats.platformCounts.ios} / {data.stats.platformCounts.web}
              </p>
            </div>
          </div>
        </div>
      </div>

      <NotificationsClient data={data} />
    </div>
  );
}
