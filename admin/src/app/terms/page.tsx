import type { Metadata } from "next";
import Link from "next/link";
import { AppIcon } from "@/components/AppIcon";
import { pageMetadata } from "@/lib/seo";

export const metadata: Metadata = pageMetadata({
  title: "Terms of Service — ExamSaver",
  description: "Read the Terms of Service governing your use of the ExamSaver application.",
  path: "/terms",
});

const LAST_UPDATED = "April 19, 2026";
const CONTACT_EMAIL = "support@examsaverapp.com";

export default function TermsOfServicePage() {
  return (
    <div className="min-h-screen bg-[#F0F4F8]">
      {/* Header */}
      <header className="bg-[#2D3186] text-white">
        <div className="max-w-4xl mx-auto px-6 py-8 flex items-center justify-between">
          <div className="flex items-center gap-3">
            <AppIcon size={36} style={{ borderRadius: 10, boxShadow: "0 4px 12px rgba(31,214,176,.35)" }} />
            <span className="text-xl font-bold tracking-tight">Exam<span style={{ color: "#5cf0d2" }}>Saver</span></span>
          </div>
          <Link
            href="/privacy"
            className="text-sm text-white/70 hover:text-white underline underline-offset-2 transition-colors"
          >
            Privacy Policy →
          </Link>
        </div>
      </header>

      {/* Hero */}
      <div className="bg-[#2D3186] text-white pb-10">
        <div className="max-w-4xl mx-auto px-6">
          <h1 className="text-3xl sm:text-4xl font-bold mb-3">Terms of Service</h1>
          <p className="text-white/70 text-sm">Last updated: {LAST_UPDATED}</p>
        </div>
      </div>

      {/* Content */}
      <main className="max-w-4xl mx-auto px-6 py-12">
        <div className="bg-white rounded-2xl shadow-sm border border-gray-100 p-8 sm:p-12 space-y-10 text-gray-700 leading-relaxed">

          {/* Intro */}
          <section>
            <p>
              These Terms of Service (&ldquo;Terms&rdquo;) govern your access to and use of the ExamSaver mobile
              application, website, and related services (collectively, the &ldquo;Service&rdquo;) provided by
              ExamSaver (&ldquo;we&rdquo;, &ldquo;our&rdquo;, or &ldquo;us&rdquo;). By creating an account or using the
              Service, you agree to be bound by these Terms. If you do not agree, do not use the Service.
            </p>
          </section>

          <Divider />

          {/* 1 */}
          <Section number="1" title="Eligibility">
            <p>
              You must be at least <strong>13 years old</strong> (or 16 in the European Union) to use the Service.
              By creating an account, you represent that you meet this age requirement. If you are under 18, you
              confirm that a parent or legal guardian has reviewed and consented to these Terms on your behalf.
            </p>
            <p>
              You may not use the Service if you have previously been banned or removed by ExamSaver, or if
              applicable law prohibits you from receiving the Service.
            </p>
          </Section>

          <Divider />

          {/* 2 */}
          <Section number="2" title="Account Registration">
            <ul>
              <li>You must provide accurate, complete, and current information when creating your account.</li>
              <li>You are responsible for maintaining the confidentiality of your password and for all activity that occurs under your account.</li>
              <li>Usernames must be 3–20 characters, may only contain lowercase letters, numbers, and underscores, and must not impersonate another person or brand.</li>
              <li>You must notify us immediately at <a href={`mailto:${CONTACT_EMAIL}`} className="text-[#2D3186] underline">{CONTACT_EMAIL}</a> if you suspect unauthorised access to your account.</li>
              <li>You may not share your account credentials or allow others to access your account.</li>
              <li>We reserve the right to suspend or terminate accounts that contain false information or violate these Terms.</li>
            </ul>
          </Section>

          <Divider />

          {/* 3 */}
          <Section number="3" title="Acceptable Use">
            <p>You agree to use the Service only for lawful purposes and in accordance with these Terms. You must not:</p>
            <ul>
              <li>Upload, share, or transmit any content that is illegal, defamatory, obscene, hateful, or infringes any third-party intellectual property rights.</li>
              <li>Use the Service to harass, bully, or intimidate other users.</li>
              <li>Attempt to gain unauthorised access to any part of the Service, our servers, or any connected systems.</li>
              <li>Reverse engineer, decompile, or attempt to extract the source code of the app.</li>
              <li>Use automated tools (bots, scrapers, crawlers) to access the Service without our written consent.</li>
              <li>Upload malware, viruses, or any code designed to damage or disrupt systems.</li>
              <li>Circumvent or attempt to circumvent any rate limits, usage quotas, or subscription restrictions.</li>
              <li>Use the Service to generate or disseminate misinformation, spam, or misleading content at scale.</li>
              <li>Use the Service in any way that could harm ExamSaver, our users, or third parties.</li>
            </ul>
            <p>
              We reserve the right to investigate violations and take appropriate action, including content removal,
              account suspension, and referral to law enforcement.
            </p>
          </Section>

          <Divider />

          {/* 4 */}
          <Section number="4" title="User Content">
            <SubSection title="4.1 Your Content">
              <p>
                You retain ownership of the documents, text, voice recordings, and other materials
                (&ldquo;User Content&rdquo;) you upload to the Service. By uploading User Content, you grant ExamSaver a
                non-exclusive, worldwide, royalty-free licence to store, process, and display your content solely
                for the purpose of providing the Service to you.
              </p>
            </SubSection>
            <SubSection title="4.2 AI-Generated Content">
              <p>
                Study sets, flashcards, MCQs, summaries, and other content generated by our AI from your
                materials (&ldquo;Generated Content&rdquo;) are provided for your personal study use. You are responsible
                for verifying the accuracy of Generated Content before relying on it for academic or professional purposes.
                We make no warranties regarding the accuracy or completeness of AI-generated outputs.
              </p>
            </SubSection>
            <SubSection title="4.3 Content Restrictions">
              <p>
                You may not upload materials that you do not have the right to use, including copyrighted textbooks,
                journal articles, or other third-party content for which you lack a licence. You bear sole responsibility
                for ensuring your uploads comply with applicable copyright law.
              </p>
            </SubSection>
            <SubSection title="4.4 Removal of Content">
              <p>
                We reserve the right to remove any User Content that violates these Terms or applicable law, without
                prior notice.
              </p>
            </SubSection>
          </Section>

          <Divider />

          {/* 5 */}
          <Section number="5" title="Subscriptions and Payments">
            <SubSection title="5.1 Free and Paid Tiers">
              <p>
                ExamSaver offers a free tier with limited features and paid subscription tiers (Standard and Premium)
                that unlock additional functionality. The features available at each tier are described in the app
                and may change over time.
              </p>
            </SubSection>
            <SubSection title="5.2 Billing">
              <p>
                Paid subscriptions are billed in advance on a monthly or annual basis. By subscribing, you authorise
                us to charge your chosen payment method for the applicable fees. All fees are stated in Nigerian Naira
                (NGN) or as otherwise displayed in the app.
              </p>
            </SubSection>
            <SubSection title="5.3 Cancellation">
              <p>
                You may cancel your subscription at any time through the app (Profile → Settings) or by contacting
                support. Cancellation takes effect at the end of the current billing period. We do not provide
                pro-rated refunds for unused portions of a subscription period, except where required by law.
              </p>
            </SubSection>
            <SubSection title="5.4 Refunds">
              <p>
                Refund requests are evaluated on a case-by-case basis. Contact{" "}
                <a href={`mailto:${CONTACT_EMAIL}`} className="text-[#2D3186] underline">{CONTACT_EMAIL}</a>{" "}
                within 7 days of a charge if you believe you were billed in error.
              </p>
            </SubSection>
            <SubSection title="5.5 Price Changes">
              <p>
                We may change subscription prices with at least 30 days&apos; advance notice delivered via email or
                in-app notification. If you do not agree to a price change, you may cancel before it takes effect.
              </p>
            </SubSection>
          </Section>

          <Divider />

          {/* 6 */}
          <Section number="6" title="Intellectual Property">
            <p>
              The Service, including its design, software, AI models, branding, and all content created by ExamSaver,
              is owned by ExamSaver and protected by copyright, trademark, and other intellectual property laws.
              These Terms do not grant you any right to use the ExamSaver name, logo, or branding without our
              prior written consent.
            </p>
            <p>
              You may not copy, distribute, modify, or create derivative works of any part of the Service without
              our explicit permission.
            </p>
          </Section>

          <Divider />

          {/* 7 */}
          <Section number="7" title="Social Features and Community Standards">
            <p>
              ExamSaver includes social features such as following other users, shared leaderboards, multiplayer
              challenges, and public competitions. When using these features:
            </p>
            <ul>
              <li>Treat other users with respect. Harassment, hate speech, or abusive behaviour will result in account suspension.</li>
              <li>Do not cheat in challenges or competitions (e.g., using answer-lookup tools, colluding with opponents).</li>
              <li>Do not share another user&apos;s personal information without their consent.</li>
              <li>Study sets you choose to share publicly may be viewed and used by other ExamSaver users.</li>
            </ul>
          </Section>

          <Divider />

          {/* 8 */}
          <Section number="8" title="Privacy">
            <p>
              Your use of the Service is also governed by our{" "}
              <Link href="/privacy" className="text-[#2D3186] underline">
                Privacy Policy
              </Link>
              , which is incorporated into these Terms by reference. By using the Service, you consent to the
              collection and use of your information as described in the Privacy Policy.
            </p>
          </Section>

          <Divider />

          {/* 9 */}
          <Section number="9" title="Third-Party Services">
            <p>
              The Service integrates with third-party providers including Google Firebase, Supabase, and payment
              processors. Your use of those services is subject to their respective terms and privacy policies.
              We are not responsible for the practices of third-party services.
            </p>
          </Section>

          <Divider />

          {/* 10 */}
          <Section number="10" title="Disclaimers">
            <p>
              THE SERVICE IS PROVIDED &ldquo;AS IS&rdquo; AND &ldquo;AS AVAILABLE&rdquo; WITHOUT WARRANTIES OF ANY KIND,
              EITHER EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO IMPLIED WARRANTIES OF MERCHANTABILITY,
              FITNESS FOR A PARTICULAR PURPOSE, AND NON-INFRINGEMENT.
            </p>
            <p>
              We do not warrant that the Service will be uninterrupted, error-free, or that AI-generated study
              content will be accurate or complete. You use AI-generated content at your own risk and should
              always verify important information from authoritative sources.
            </p>
          </Section>

          <Divider />

          {/* 11 */}
          <Section number="11" title="Limitation of Liability">
            <p>
              TO THE MAXIMUM EXTENT PERMITTED BY APPLICABLE LAW, EXAMSAVER SHALL NOT BE LIABLE FOR ANY INDIRECT,
              INCIDENTAL, SPECIAL, CONSEQUENTIAL, OR PUNITIVE DAMAGES, INCLUDING BUT NOT LIMITED TO LOSS OF DATA,
              LOSS OF PROFITS, OR LOSS OF GOODWILL, ARISING OUT OF OR IN CONNECTION WITH YOUR USE OF THE SERVICE,
              EVEN IF WE HAVE BEEN ADVISED OF THE POSSIBILITY OF SUCH DAMAGES.
            </p>
            <p>
              IN NO EVENT SHALL EXAMSAVER&apos;S TOTAL LIABILITY TO YOU EXCEED THE GREATER OF (A) THE AMOUNT YOU
              PAID TO EXAMSAVER IN THE 12 MONTHS PRECEDING THE CLAIM, OR (B) ONE HUNDRED NAIRA (₦100).
            </p>
          </Section>

          <Divider />

          {/* 12 */}
          <Section number="12" title="Indemnification">
            <p>
              You agree to indemnify, defend, and hold harmless ExamSaver and its officers, employees, and agents
              from and against any claims, liabilities, damages, losses, and expenses (including reasonable legal
              fees) arising out of or in any way connected with: (a) your access to or use of the Service;
              (b) your User Content; (c) your violation of these Terms; or (d) your violation of any third-party
              right.
            </p>
          </Section>

          <Divider />

          {/* 13 */}
          <Section number="13" title="Termination">
            <SubSection title="13.1 By You">
              <p>
                You may stop using the Service and delete your account at any time. Deletion requests can be
                initiated from Profile → Settings, or by contacting support.
              </p>
            </SubSection>
            <SubSection title="13.2 By ExamSaver">
              <p>
                We may suspend or terminate your account, with or without notice, if you violate these Terms,
                engage in fraudulent activity, or if we are required to do so by law. Upon termination, your
                right to use the Service immediately ceases. Sections 4, 6, 10, 11, 12, and 15 survive termination.
              </p>
            </SubSection>
          </Section>

          <Divider />

          {/* 14 */}
          <Section number="14" title="Changes to These Terms">
            <p>
              We may revise these Terms at any time. We will provide at least <strong>14 days&apos; notice</strong>{" "}
              of material changes via in-app notification or email. If you continue to use the Service after
              changes take effect, you accept the revised Terms. If you do not agree, you may close your account
              before the changes take effect.
            </p>
          </Section>

          <Divider />

          {/* 15 */}
          <Section number="15" title="Governing Law and Disputes">
            <p>
              These Terms are governed by the laws of the Federal Republic of Nigeria, without regard to its
              conflict of law provisions. Any dispute arising out of these Terms or your use of the Service
              shall be subject to the exclusive jurisdiction of the courts of Nigeria.
            </p>
            <p>
              Before initiating formal proceedings, you agree to first contact us at{" "}
              <a href={`mailto:${CONTACT_EMAIL}`} className="text-[#2D3186] underline">{CONTACT_EMAIL}</a>{" "}
              and attempt to resolve the dispute informally within 30 days.
            </p>
          </Section>

          <Divider />

          {/* 16 */}
          <Section number="16" title="Contact Us">
            <p>
              Questions about these Terms? Contact us:
            </p>
            <div className="mt-4 p-5 bg-[#F0F4F8] rounded-xl text-sm space-y-1">
              <p className="font-semibold text-[#2D3186]">ExamSaver Support</p>
              <p>
                Email:{" "}
                <a href={`mailto:${CONTACT_EMAIL}`} className="text-[#2D3186] underline">
                  {CONTACT_EMAIL}
                </a>
              </p>
            </div>
          </Section>

        </div>

        {/* Footer */}
        <footer className="mt-10 text-center text-sm text-gray-400 space-y-2">
          <p>
            <Link href="/privacy" className="text-[#2D3186] hover:underline">Privacy Policy</Link>
            {" · "}
            <Link href="/terms" className="text-[#2D3186] hover:underline">Terms of Service</Link>
          </p>
          <p>© {new Date().getFullYear()} ExamSaver. All rights reserved.</p>
        </footer>
      </main>
    </div>
  );
}

// ── Sub-components ─────────────────────────────────────────────────────────────

function Divider() {
  return <hr className="border-gray-100" />;
}

function Section({
  number,
  title,
  children,
}: {
  number: string;
  title: string;
  children: React.ReactNode;
}) {
  return (
    <section>
      <h2 className="text-xl font-bold text-[#2D3186] mb-4">
        {number}. {title}
      </h2>
      <div className="space-y-4">{children}</div>
    </section>
  );
}

function SubSection({
  title,
  children,
}: {
  title: string;
  children: React.ReactNode;
}) {
  return (
    <div className="space-y-2">
      <h3 className="font-semibold text-gray-800">{title}</h3>
      <div className="pl-1 space-y-3 [&_ul]:list-disc [&_ul]:pl-5 [&_ul]:space-y-1.5">{children}</div>
    </div>
  );
}
