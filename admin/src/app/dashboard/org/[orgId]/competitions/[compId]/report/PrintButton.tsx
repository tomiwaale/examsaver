"use client";

import { Printer } from "lucide-react";

/**
 * Saving as PDF is the browser's print dialog — no server-side renderer and no
 * extra dependency, and the org gets their own page size and margins.
 */
export default function PrintButton() {
  return (
    <button
      onClick={() => window.print()}
      className="no-print inline-flex items-center gap-2 bg-primary text-white px-4 py-2 rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors"
    >
      <Printer className="w-4 h-4" />
      Print / Save as PDF
    </button>
  );
}
