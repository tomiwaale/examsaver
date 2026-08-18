import type { Metadata } from "next";
import Link from "next/link";
import { AppIcon } from "@/components/AppIcon";
import { pageMetadata } from "@/lib/seo";

export const metadata: Metadata = pageMetadata({
  title: "Privacy Policy — ExamSaver",
  description: "Learn how ExamSaver collects, uses, and protects your personal information.",
  path: "/privacy",
});

const LAST_UPDATED = "April 19, 2026";
const CONTACT_EMAIL = "privacy@examsaverapp.com";

export default function PrivacyPolicyPage() {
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
            href="/terms"
            className="text-sm text-white/70 hover:text-white underline underline-offset-2 transition-colors"
          >
            Terms of Service →
          </Link>
        </div>
      </header>

      {/* Hero */}
      <div className="bg-[#2D3186] text-white pb-10">
        <div className="max-w-4xl mx-auto px-6">
          <h1 className="text-3xl sm:text-4xl font-bold mb-3">Privacy Policy</h1>
          <p className="text-white/70 text-sm">Last updated: {LAST_UPDATED}</p>
        </div>
      </div>

      {/* Content */}
      <main className="max-w-4xl mx-auto px-6 py-12">
        <div className="bg-white rounded-2xl shadow-sm border border-gray-100 p-8 sm:p-12 space-y-10 text-gray-700 leading-relaxed">

          {/* Intro */}
          <section>
            <p className="text-base">
              ExamSaver (&ldquo;we&rdquo;, &ldquo;our&rdquo;, or &ldquo;us&rdquo;) is committed to protecting your privacy.
              This Privacy Policy explains how we collect, use, disclose, and safeguard your information when you use
              our mobile application and related services (collectively, the &ldquo;Service&rdquo;). Please read this
              policy carefully. If you do not agree with the terms of this policy, please do not use the Service.
            </p>
          </section>

          <Divider />

          {/* 1 */}
          <Section number="1" title="Information We Collect">
            <SubSection title="1.1 Information You Provide Directly">
              <p>When you create an account or use the Service, we collect:</p>
              <ul>
                <li><strong>Account information:</strong> Full name, username, email address, and password (stored as a secure hash).</li>
                <li><strong>Phone number:</strong> Collected during registration and verified via a one-time SMS code to secure your account and enable friend discovery.</li>
                <li><strong>Profile information:</strong> Profile picture, biography, school name, and course of study — all optional and provided at your discretion.</li>
                <li><strong>Study materials:</strong> Documents, text, images, and voice recordings you upload for AI processing into flashcards, quizzes, and summaries.</li>
                <li><strong>User-generated content:</strong> Quiz answers, chat messages sent to the AI assistant, and responses submitted during challenges and competitions.</li>
                <li><strong>Communications:</strong> Messages or inquiries you send to our support team.</li>
              </ul>
            </SubSection>

            <SubSection title="1.2 Information Collected Automatically">
              <p>When you use the Service, we automatically collect:</p>
              <ul>
                <li><strong>Usage data:</strong> Features accessed, screens visited, time spent in-app, and session start/end times.</li>
                <li><strong>Study performance data:</strong> Flashcard review responses, quiz scores, spaced-repetition intervals, and challenge results.</li>
                <li><strong>Engagement data:</strong> XP earned, streak counts, and activity feed events.</li>
                <li><strong>Device information:</strong> Device type, operating system version, and a push-notification token (FCM token) used to deliver alerts.</li>
                <li><strong>Log data:</strong> IP address, error reports, and diagnostic information generated when the app crashes or encounters errors.</li>
              </ul>
            </SubSection>

            <SubSection title="1.3 Information from Your Device (With Permission)">
              <ul>
                <li>
                  <strong>Contacts:</strong> If you grant permission, we read phone numbers and email addresses from your device contacts
                  solely to identify existing ExamSaver users so you can connect with friends. We transmit only normalised digits
                  and lowercase email strings — contact names are never sent. We do not store your full contact list on our servers.
                </li>
                <li>
                  <strong>Microphone / Audio:</strong> If you use the voice-note feature, we record audio and upload it to our servers
                  for AI processing. Recordings are processed to generate study content and are retained as part of your materials.
                </li>
                <li>
                  <strong>Camera / Photo library:</strong> If you update your profile picture, we access your camera or photo library only
                  to obtain the image you select. Images are uploaded to secure cloud storage.
                </li>
              </ul>
            </SubSection>
          </Section>

          <Divider />

          {/* 2 */}
          <Section number="2" title="How We Use Your Information">
            <p>We use the information we collect to:</p>
            <ul>
              <li>Create and manage your account and authenticate your identity.</li>
              <li>Provide the core Service: AI-powered study set generation, practice sessions, challenges, and competitions.</li>
              <li>Personalise your experience through spaced-repetition scheduling, streak tracking, and XP rewards.</li>
              <li>Send push notifications for streaks, challenge invites, daily reminders, and friend activity (you can opt out in Settings).</li>
              <li>Enable social features such as following other users, leaderboards, and shared study sets.</li>
              <li>Process payments and manage your subscription tier.</li>
              <li>Detect and prevent fraud, abuse, and violations of our Terms of Service.</li>
              <li>Improve the Service through aggregated, de-identified analytics.</li>
              <li>Comply with legal obligations.</li>
            </ul>
            <p>
              We do <strong>not</strong> sell your personal information to third parties. We do not use your study
              content to train AI models without your explicit consent.
            </p>
          </Section>

          <Divider />

          {/* 3 */}
          <Section number="3" title="How We Share Your Information">
            <SubSection title="3.1 Service Providers">
              <p>
                We share information with trusted third-party service providers who process data on our behalf,
                under strict data-processing agreements:
              </p>
              <table className="w-full text-sm border-collapse mt-4">
                <thead>
                  <tr className="bg-[#F0F4F8]">
                    <th className="text-left p-3 border border-gray-200 font-semibold">Provider</th>
                    <th className="text-left p-3 border border-gray-200 font-semibold">Purpose</th>
                    <th className="text-left p-3 border border-gray-200 font-semibold">Data Shared</th>
                  </tr>
                </thead>
                <tbody>
                  <tr>
                    <td className="p-3 border border-gray-200">Supabase</td>
                    <td className="p-3 border border-gray-200">Database, authentication, file storage, real-time features</td>
                    <td className="p-3 border border-gray-200">All account and usage data</td>
                  </tr>
                  <tr className="bg-gray-50">
                    <td className="p-3 border border-gray-200">Google Firebase</td>
                    <td className="p-3 border border-gray-200">Phone OTP verification; push notifications (FCM)</td>
                    <td className="p-3 border border-gray-200">Phone number; device FCM token</td>
                  </tr>
                  <tr>
                    <td className="p-3 border border-gray-200">Railway</td>
                    <td className="p-3 border border-gray-200">Backend API server (AI processing, document handling)</td>
                    <td className="p-3 border border-gray-200">Uploaded documents; AI requests</td>
                  </tr>
                  <tr className="bg-gray-50">
                    <td className="p-3 border border-gray-200">Payment Processor</td>
                    <td className="p-3 border border-gray-200">Subscription billing</td>
                    <td className="p-3 border border-gray-200">Payment details (handled directly by processor; we do not store card data)</td>
                  </tr>
                  <tr>
                    <td className="p-3 border border-gray-200">Google Fonts CDN</td>
                    <td className="p-3 border border-gray-200">Font delivery</td>
                    <td className="p-3 border border-gray-200">Device IP address (standard CDN request)</td>
                  </tr>
                </tbody>
              </table>
            </SubSection>

            <SubSection title="3.2 Public Profile Information">
              <p>
                Your username, display name, profile picture, XP level, and streak count are visible to
                other ExamSaver users through the leaderboard, social feed, and user search. You may limit
                this by adjusting your privacy settings.
              </p>
            </SubSection>

            <SubSection title="3.3 Legal Requirements">
              <p>
                We may disclose your information if required by law, court order, or governmental authority,
                or when we believe disclosure is necessary to protect the rights, property, or safety of
                ExamSaver, our users, or the public.
              </p>
            </SubSection>

            <SubSection title="3.4 Business Transfers">
              <p>
                If ExamSaver is acquired, merged, or sold, your information may be transferred as part of
                that transaction. We will notify you via email or in-app notice before your data becomes
                subject to a different privacy policy.
              </p>
            </SubSection>
          </Section>

          <Divider />

          {/* 4 */}
          <Section number="4" title="Data Retention">
            <ul>
              <li><strong>Account data</strong> is retained for as long as your account is active.</li>
              <li><strong>Study materials and generated content</strong> are retained until you delete them or close your account.</li>
              <li><strong>Usage and engagement data</strong> is retained for up to 24 months for analytics, then aggregated or deleted.</li>
              <li><strong>Push tokens</strong> are deleted when you sign out or uninstall the app.</li>
              <li>
                When you delete your account, we delete or anonymise your personal data within <strong>30 days</strong>,
                except where retention is required by law or for legitimate business purposes (e.g., fraud prevention records).
              </li>
            </ul>
          </Section>

          <Divider />

          {/* 5 */}
          <Section number="5" title="Data Security">
            <p>
              We implement industry-standard security measures to protect your information:
            </p>
            <ul>
              <li>All data is transmitted over encrypted HTTPS connections (TLS 1.2+).</li>
              <li>Passwords are hashed and salted; we never store plaintext passwords.</li>
              <li>Database access is protected by row-level security (RLS) policies ensuring users can only access their own data.</li>
              <li>File storage buckets are access-controlled; documents and avatars are not publicly listable.</li>
              <li>We use short-lived JWT access tokens for API authentication.</li>
            </ul>
            <p>
              No method of electronic storage or transmission is 100% secure. If you believe your account has been
              compromised, contact us immediately at{" "}
              <a href={`mailto:${CONTACT_EMAIL}`} className="text-[#2D3186] underline">{CONTACT_EMAIL}</a>.
            </p>
          </Section>

          <Divider />

          {/* 6 */}
          <Section number="6" title="Your Rights and Choices">
            <p>Depending on your location, you may have the following rights regarding your personal data:</p>
            <ul>
              <li><strong>Access:</strong> Request a copy of the personal data we hold about you.</li>
              <li><strong>Correction:</strong> Update or correct inaccurate information directly in the app (Profile → Edit Profile) or by contacting us.</li>
              <li><strong>Deletion:</strong> Request deletion of your account and associated personal data. Go to Profile → Settings → Delete Account, or email us.</li>
              <li><strong>Portability:</strong> Export your study sets and quiz data via Profile → Export Data (Premium feature).</li>
              <li><strong>Opt-out of notifications:</strong> Disable push notifications at any time in Profile → Settings → Notifications, or through your device settings.</li>
              <li><strong>Contacts permission:</strong> Revoke contacts access at any time through your device&apos;s app permission settings. Friend-discovery features will no longer function.</li>
              <li><strong>Microphone permission:</strong> Revoke microphone access at any time. Voice-note uploads will no longer function.</li>
            </ul>
            <p>
              To exercise your rights, contact us at{" "}
              <a href={`mailto:${CONTACT_EMAIL}`} className="text-[#2D3186] underline">{CONTACT_EMAIL}</a>.
              We will respond within 30 days.
            </p>
          </Section>

          <Divider />

          {/* 7 */}
          <Section number="7" title="Children's Privacy">
            <p>
              The Service is not directed to children under the age of <strong>13</strong> (or 16 in certain
              jurisdictions). We do not knowingly collect personal information from children under these ages.
              If you believe a child has provided us with personal information without parental consent, please
              contact us and we will delete the information promptly.
            </p>
          </Section>

          <Divider />

          {/* 8 */}
          <Section number="8" title="International Data Transfers">
            <p>
              ExamSaver is operated from Nigeria. Our service providers (Supabase, Google Firebase, Railway) may
              store and process your data in data centres located in the United States, European Union, or other
              regions. By using the Service, you consent to the transfer of your information to these regions,
              which may have different data protection laws than your country of residence.
            </p>
          </Section>

          <Divider />

          {/* 9 */}
          <Section number="9" title="Third-Party Links and Services">
            <p>
              The Service may contain links to third-party websites or services (e.g., the payment checkout page).
              This Privacy Policy does not apply to those third-party services. We encourage you to review the
              privacy policies of any third-party services you visit.
            </p>
          </Section>

          <Divider />

          {/* 10 */}
          <Section number="10" title="Changes to This Privacy Policy">
            <p>
              We may update this Privacy Policy from time to time. We will notify you of material changes by:
            </p>
            <ul>
              <li>Updating the &ldquo;Last updated&rdquo; date at the top of this page.</li>
              <li>Sending an in-app notification or email when changes are significant.</li>
            </ul>
            <p>
              Your continued use of the Service after the effective date constitutes your acceptance of the
              revised policy.
            </p>
          </Section>

          <Divider />

          {/* 11 */}
          <Section number="11" title="Contact Us">
            <p>
              If you have questions, concerns, or requests regarding this Privacy Policy or our data practices,
              please contact us:
            </p>
            <div className="mt-4 p-5 bg-[#F0F4F8] rounded-xl text-sm space-y-1">
              <p className="font-semibold text-[#2D3186]">ExamSaver</p>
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
