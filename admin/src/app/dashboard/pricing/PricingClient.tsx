"use client";

import { useState } from "react";
import { AlertTriangle, CheckCircle2, Loader2, Save, XCircle } from "lucide-react";
import { cn } from "@/lib/utils";

export type PlanRow = {
  id: "standard" | "premium";
  display_name: string;
  weekly_price_ngn: number;
  weekly_price_usd: number;
  monthly_price_ngn: number;
  monthly_price_usd: number;
  yearly_price_ngn: number;
  yearly_price_usd: number;
};

type Editable = {
  weekly_price_ngn: string;
  weekly_price_usd: string;
  monthly_price_ngn: string;
  monthly_price_usd: string;
  yearly_price_ngn: string;
  yearly_price_usd: string;
};

type FieldDef = { key: keyof Editable; label: string; symbol: string; step: string };

const FIELDS: FieldDef[] = [
  { key: "weekly_price_ngn", label: "Weekly", symbol: "₦", step: "1" },
  { key: "weekly_price_usd", label: "Weekly", symbol: "$", step: "0.01" },
  { key: "monthly_price_ngn", label: "Monthly", symbol: "₦", step: "1" },
  { key: "monthly_price_usd", label: "Monthly", symbol: "$", step: "0.01" },
  { key: "yearly_price_ngn", label: "Yearly", symbol: "₦", step: "1" },
  { key: "yearly_price_usd", label: "Yearly", symbol: "$", step: "0.01" },
];

function toEditable(p: PlanRow): Editable {
  return {
    weekly_price_ngn: String(p.weekly_price_ngn ?? 0),
    weekly_price_usd: String(p.weekly_price_usd ?? 0),
    monthly_price_ngn: String(p.monthly_price_ngn ?? 0),
    monthly_price_usd: String(p.monthly_price_usd ?? 0),
    yearly_price_ngn: String(p.yearly_price_ngn ?? 0),
    yearly_price_usd: String(p.yearly_price_usd ?? 0),
  };
}

export default function PricingClient({ initialPlans }: { initialPlans: PlanRow[] }) {
  const [values, setValues] = useState<Record<string, Editable>>(() =>
    Object.fromEntries(initialPlans.map((p) => [p.id, toEditable(p)]))
  );
  const [saving, setSaving] = useState<string | null>(null);
  const [feedback, setFeedback] = useState<Record<string, { ok: boolean; text: string }>>({});

  function setField(id: string, key: keyof Editable, value: string) {
    setValues((prev) => ({ ...prev, [id]: { ...prev[id], [key]: value } }));
    setFeedback((prev) => ({ ...prev, [id]: undefined as never }));
  }

  async function save(id: string) {
    setSaving(id);
    setFeedback((prev) => ({ ...prev, [id]: undefined as never }));
    try {
      const v = values[id];
      const res = await fetch("/api/admin/plans", {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          id,
          weekly_price_ngn: Number(v.weekly_price_ngn),
          weekly_price_usd: Number(v.weekly_price_usd),
          monthly_price_ngn: Number(v.monthly_price_ngn),
          monthly_price_usd: Number(v.monthly_price_usd),
          yearly_price_ngn: Number(v.yearly_price_ngn),
          yearly_price_usd: Number(v.yearly_price_usd),
        }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || "Failed to save");
      setFeedback((prev) => ({
        ...prev,
        [id]: { ok: true, text: "Saved — new subscriptions will use these prices." },
      }));
    } catch (err) {
      setFeedback((prev) => ({
        ...prev,
        [id]: { ok: false, text: err instanceof Error ? err.message : "Failed to save" },
      }));
    } finally {
      setSaving(null);
    }
  }

  return (
    <div className="space-y-6">
      {/* Caveats */}
      <div className="card bg-amber-50 border-amber-200">
        <div className="flex gap-3">
          <AlertTriangle className="w-5 h-5 text-amber-600 flex-shrink-0 mt-0.5" />
          <div className="text-sm text-amber-900 space-y-1">
            <p className="font-semibold">Before you change prices</p>
            <ul className="list-disc pl-5 space-y-1 text-amber-800">
              <li>
                These are <strong>web / Flutterwave</strong> prices only. Google
                Play in-app prices must be changed in the Play Console.
              </li>
              <li>
                Existing subscribers keep their current price — changes only apply
                to <strong>new</strong> subscriptions.
              </li>
              <li>Monthly NGN uses whole Naira; USD allows cents.</li>
            </ul>
          </div>
        </div>
      </div>

      <div className="grid gap-6 lg:grid-cols-2">
        {initialPlans.map((plan) => {
          const v = values[plan.id];
          const fb = feedback[plan.id];
          const isSaving = saving === plan.id;
          return (
            <div key={plan.id} className="card">
              <div className="flex items-center justify-between mb-4">
                <h2 className="text-lg font-bold text-gray-900">
                  {plan.display_name}
                </h2>
                <span className="badge bg-primary/10 text-primary capitalize">
                  {plan.id}
                </span>
              </div>

              <div className="grid grid-cols-2 gap-4">
                {FIELDS.map((f) => (
                  <div key={f.key}>
                    <label className="block text-xs font-medium text-gray-500 mb-1">
                      {f.label} ({f.symbol === "₦" ? "NGN" : "USD"})
                    </label>
                    <div className="relative">
                      <span className="absolute left-3 top-1/2 -translate-y-1/2 text-gray-400 text-sm">
                        {f.symbol}
                      </span>
                      <input
                        type="number"
                        min="0"
                        step={f.step}
                        inputMode="decimal"
                        className="input pl-7"
                        value={v?.[f.key] ?? ""}
                        onChange={(e) => setField(plan.id, f.key, e.target.value)}
                      />
                    </div>
                  </div>
                ))}
              </div>

              <div className="mt-5 flex items-center gap-3">
                <button
                  onClick={() => save(plan.id)}
                  disabled={isSaving}
                  className="btn-primary inline-flex items-center gap-2"
                >
                  {isSaving ? (
                    <Loader2 className="w-4 h-4 animate-spin" />
                  ) : (
                    <Save className="w-4 h-4" />
                  )}
                  Save {plan.display_name}
                </button>
                {fb && (
                  <span
                    className={cn(
                      "inline-flex items-center gap-1.5 text-sm",
                      fb.ok ? "text-emerald-600" : "text-red-600"
                    )}
                  >
                    {fb.ok ? (
                      <CheckCircle2 className="w-4 h-4" />
                    ) : (
                      <XCircle className="w-4 h-4" />
                    )}
                    {fb.text}
                  </span>
                )}
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
}
