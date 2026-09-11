import { createAdminClient } from "@/lib/supabase/server";
import PricingClient, { PlanRow } from "./PricingClient";

async function getPlans(): Promise<PlanRow[]> {
  const supabase = createAdminClient() as any;
  const { data } = await supabase
    .from("subscription_plans")
    .select(
      "id, display_name, weekly_price_ngn, weekly_price_usd, " +
        "monthly_price_ngn, monthly_price_usd, yearly_price_ngn, yearly_price_usd"
    )
    .in("id", ["standard", "premium"])
    .order("sort_order", { ascending: true });
  return (data ?? []) as PlanRow[];
}

export default async function PricingPage() {
  const plans = await getPlans();

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-bold text-gray-900">Plan Pricing</h1>
        <p className="text-sm text-gray-500 mt-1">
          Edit the prices charged on the web (Flutterwave). Changes take effect
          immediately for new checkouts.
        </p>
      </div>
      <PricingClient initialPlans={plans} />
    </div>
  );
}
