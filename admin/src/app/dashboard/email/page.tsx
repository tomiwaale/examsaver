import { Mail, Upload, UserMinus, Users } from "lucide-react";
import StatCard from "@/components/ui/StatCard";
import { createAdminClient } from "@/lib/supabase/server";
import { formatNumber } from "@/lib/utils";
import EmailCampaignClient from "./EmailCampaignClient";

type ContactRow = {
  source: "app_user" | "import";
  import_batch: string | null;
  unsubscribed_at: string | null;
};

type CampaignRow = {
  id: string;
  subject: string;
  status: "draft" | "sending" | "sent" | "failed";
  target_count: number;
  sent_count: number;
  failed_count: number;
  created_at: string;
  sent_at: string | null;
};

async function getEmailData() {
  const supabase = createAdminClient() as any;

  const [{ data: contacts }, { data: campaigns }] = await Promise.all([
    supabase
      .from("marketing_contacts")
      .select("source, import_batch, unsubscribed_at"),
    supabase
      .from("email_campaigns")
      .select("id, subject, status, target_count, sent_count, failed_count, created_at, sent_at")
      .order("created_at", { ascending: false })
      .limit(10),
  ]);

  const rows = (contacts ?? []) as ContactRow[];
  const appUsers = rows.filter((row) => row.source === "app_user").length;
  const imported = rows.filter((row) => row.source === "import").length;
  const unsubscribed = rows.filter((row) => row.unsubscribed_at).length;

  const importBatches = Array.from(
    new Set(
      rows
        .filter((row) => row.source === "import" && row.import_batch)
        .map((row) => row.import_batch as string)
    )
  ).sort();

  return {
    stats: {
      totalContacts: rows.length,
      appUsers,
      imported,
      unsubscribed,
    },
    importBatches,
    recentCampaigns: (campaigns ?? []) as CampaignRow[],
  };
}

export default async function EmailPage() {
  const data = await getEmailData();

  return (
    <div className="space-y-6">
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3 sm:gap-5">
        <StatCard
          title="Total Contacts"
          value={formatNumber(data.stats.totalContacts)}
          icon={Users}
          iconColor="text-primary"
          iconBg="bg-primary/10"
        />
        <StatCard
          title="App Users"
          value={formatNumber(data.stats.appUsers)}
          icon={Mail}
          iconColor="text-blue-600"
          iconBg="bg-blue-50"
        />
        <StatCard
          title="Imported Contacts"
          value={formatNumber(data.stats.imported)}
          icon={Upload}
          iconColor="text-amber-600"
          iconBg="bg-amber-50"
        />
        <StatCard
          title="Unsubscribed"
          value={formatNumber(data.stats.unsubscribed)}
          icon={UserMinus}
          iconColor="text-red-600"
          iconBg="bg-red-50"
        />
      </div>

      <div className="card bg-gradient-to-br from-primary-950 via-primary to-primary-700 text-white border-0 overflow-hidden">
        <div className="max-w-2xl">
          <p className="text-xs uppercase tracking-[0.24em] text-white/60 font-semibold">
            Campaign Center
          </p>
          <h2 className="text-2xl font-bold mt-2">Send an email campaign without leaving the dashboard.</h2>
          <p className="text-sm text-white/70 mt-2">
            Reach existing ExamSaver users by plan or geography, an imported list like a migration
            from another platform, or both — preview the audience first, then send.
          </p>
        </div>
      </div>

      <EmailCampaignClient data={data} />
    </div>
  );
}
