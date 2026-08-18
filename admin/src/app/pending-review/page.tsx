import type { Metadata } from "next";
import Link from "next/link";
import { noindexMetadata } from "@/lib/seo";
import { Clock, CheckCircle2, XCircle, Mail } from "lucide-react";

export const metadata: Metadata = noindexMetadata("Application pending review");

interface Props {
  searchParams: Promise<{ status?: string; org?: string }>;
}

export default async function PendingReviewPage({ searchParams }: Props) {
  const { status } = await searchParams;
  const isRejected = status === "rejected";

  return (
    <div className="min-h-screen bg-gradient-to-br from-primary-900 via-primary to-primary-600 flex items-center justify-center p-4">
      <div className="w-full max-w-md">
        <div className="bg-white rounded-2xl shadow-2xl p-8 text-center">
          {/* Icon */}
          <div className={`w-16 h-16 rounded-2xl flex items-center justify-center mx-auto mb-6 ${
            isRejected ? "bg-red-100" : "bg-amber-100"
          }`}>
            {isRejected ? (
              <XCircle className="w-8 h-8 text-red-500" />
            ) : (
              <Clock className="w-8 h-8 text-amber-500" />
            )}
          </div>

          {isRejected ? (
            <>
              <h1 className="text-2xl font-bold text-gray-900 mb-2">Application not approved</h1>
              <p className="text-gray-500 text-sm leading-relaxed mb-6">
                Unfortunately your organisation application was not approved at this time.
                If you believe this is a mistake or would like more information, please contact us.
              </p>
            </>
          ) : (
            <>
              <h1 className="text-2xl font-bold text-gray-900 mb-2">Application received!</h1>
              <p className="text-gray-500 text-sm leading-relaxed mb-2">
                Your organisation application is under review. We typically respond within 1–2 business days.
              </p>
              <p className="text-gray-500 text-sm leading-relaxed mb-6">
                We&apos;ll send an email to your registered address as soon as it&apos;s approved.
              </p>

              {/* What happens next */}
              <div className="bg-gray-50 rounded-xl p-4 text-left space-y-3 mb-6">
                <p className="text-xs font-semibold text-gray-500 uppercase tracking-wide">What happens next</p>
                {[
                  { icon: Clock,         text: "Our team reviews your application (1–2 business days)" },
                  { icon: Mail,          text: "You receive an email with the decision" },
                  { icon: CheckCircle2,  text: "Once approved, log back in to access your dashboard" },
                ].map(({ icon: Icon, text }, i) => (
                  <div key={i} className="flex items-start gap-3">
                    <div className="w-6 h-6 rounded-full bg-primary/10 flex items-center justify-center flex-shrink-0 mt-0.5">
                      <Icon className="w-3.5 h-3.5 text-primary" />
                    </div>
                    <p className="text-sm text-gray-600">{text}</p>
                  </div>
                ))}
              </div>
            </>
          )}

          <div className="flex flex-col sm:flex-row gap-3 justify-center">
            <a
              href="mailto:support@examsaver.app"
              className="inline-flex items-center justify-center gap-2 px-5 py-2.5 border border-gray-200 text-gray-700 rounded-xl text-sm font-medium hover:bg-gray-50 transition-colors"
            >
              <Mail className="w-4 h-4" />
              Contact support
            </a>
            <Link
              href="/login"
              className="inline-flex items-center justify-center px-5 py-2.5 bg-primary text-white rounded-xl text-sm font-medium hover:bg-primary/90 transition-colors"
            >
              Back to login
            </Link>
          </div>
        </div>

        <p className="text-center text-white/40 text-xs mt-6">
          ExamSaver · Organisation Portal
        </p>
      </div>
    </div>
  );
}
