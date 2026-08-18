import type { Metadata } from "next";
import Link from "next/link";
import { noindexMetadata } from "@/lib/seo";
import { ShieldOff, Building2 } from "lucide-react";

export const metadata: Metadata = noindexMetadata("No access");

export default function NoAccessPage() {
  return (
    <div className="min-h-screen bg-gradient-to-br from-primary-900 via-primary to-primary-600 flex items-center justify-center p-4">
      <div className="max-w-md w-full">
        <div className="bg-white rounded-2xl shadow-2xl p-8 text-center">
          <div className="w-16 h-16 bg-gray-100 rounded-2xl flex items-center justify-center mx-auto mb-6">
            <ShieldOff className="w-8 h-8 text-gray-400" />
          </div>
          <h1 className="text-2xl font-bold text-gray-900 mb-2">No access</h1>
          <p className="text-gray-500 text-sm leading-relaxed mb-8">
            Your account isn&apos;t linked to an organisation yet. Register your institution
            to host quiz competitions on ExamSaver, or contact us if you were already invited.
          </p>

          {/* Primary CTA — register */}
          <Link
            href="/register"
            className="flex items-center justify-center gap-2 w-full bg-primary text-white px-5 py-3 rounded-xl text-sm font-semibold hover:bg-primary/90 transition-colors mb-3"
          >
            <Building2 className="w-4 h-4" />
            Register your institution
          </Link>

          <div className="flex gap-3">
            <Link
              href="/login"
              className="flex-1 inline-flex items-center justify-center px-5 py-2.5 border border-gray-200 text-gray-700 rounded-xl text-sm font-medium hover:bg-gray-50 transition-colors"
            >
              Back to login
            </Link>
            <a
              href="mailto:support@examsaver.app"
              className="flex-1 inline-flex items-center justify-center px-5 py-2.5 border border-gray-200 text-gray-700 rounded-xl text-sm font-medium hover:bg-gray-50 transition-colors"
            >
              Contact support
            </a>
          </div>
        </div>
      </div>
    </div>
  );
}
