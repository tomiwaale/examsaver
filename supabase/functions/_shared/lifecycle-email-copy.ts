/**
 * Copy for the automated lifecycle emails (welcome + onboarding follow-ups).
 * Mirrors notification-copy.ts's role for push. Every template MUST contain the
 * literal "{{unsubscribe_url}}" placeholder — sendEmailBatch personalises it and
 * the send would otherwise leak a broken unsubscribe link.
 */

export type LifecycleStep = "welcome" | "followup_1" | "followup_2";

export type LifecycleEmail = {
  subject: string;
  html: string;
};

const APP_URL = "https://examsaverapp.com";

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function firstName(displayName: string | null | undefined): string {
  const trimmed = (displayName ?? "").trim();
  if (!trimmed) return "there";
  return trimmed.split(/\s+/)[0];
}

/** Wraps body markup in a simple, email-client-safe shell with an unsubscribe footer. */
function layout(bodyHtml: string): string {
  return `<!DOCTYPE html>
<html>
  <body style="margin:0;padding:0;background:#f3f4f6;">
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f3f4f6;padding:24px 0;">
      <tr>
        <td align="center">
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:16px;overflow:hidden;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;">
            <tr>
              <td style="background:#4f46e5;padding:24px 32px;">
                <span style="color:#ffffff;font-size:20px;font-weight:700;letter-spacing:-0.01em;">ExamSaver</span>
              </td>
            </tr>
            <tr>
              <td style="padding:32px;color:#111827;font-size:15px;line-height:1.6;">
                ${bodyHtml}
              </td>
            </tr>
            <tr>
              <td style="padding:0 32px 28px;color:#9ca3af;font-size:12px;line-height:1.5;">
                You're receiving this because you signed up for ExamSaver.<br />
                <a href="{{unsubscribe_url}}" style="color:#9ca3af;text-decoration:underline;">Unsubscribe</a>
              </td>
            </tr>
          </table>
        </td>
      </tr>
    </table>
  </body>
</html>`;
}

function ctaButton(label: string, href: string): string {
  return `<table role="presentation" cellpadding="0" cellspacing="0" style="margin:24px 0;">
    <tr>
      <td style="border-radius:10px;background:#4f46e5;">
        <a href="${href}" style="display:inline-block;padding:12px 24px;color:#ffffff;font-size:15px;font-weight:600;text-decoration:none;border-radius:10px;">${label}</a>
      </td>
    </tr>
  </table>`;
}

/** Names their own subject when we know it — a concrete first move. */
function firstQuizPrompt(subject: string | null | undefined): string {
  const topic = (subject ?? "").trim();
  return topic
    ? `Type <strong>${escapeHtml(topic)}</strong> — or any topic you're studying — and`
    : "Type any topic you're studying and";
}

/**
 * What we know about the recipient beyond their name. Only followup_1 uses it:
 * three days in, "have you made your first quiz yet?" is the wrong question
 * for someone who already has, and the right one needs to be answerable in
 * two minutes by someone who hasn't.
 */
export type LifecycleContext = {
  /** Has earned any XP — i.e. finished at least one study session. */
  activated?: boolean;
  /** First subject they picked in onboarding (profiles.study_subjects). */
  subject?: string | null;
};

export function lifecycleEmail(
  step: LifecycleStep,
  displayName: string | null,
  context: LifecycleContext = {},
): LifecycleEmail {
  const name = escapeHtml(firstName(displayName));

  switch (step) {
    case "welcome":
      return {
        subject: "Welcome to ExamSaver 🎉",
        html: layout(
          `<p style="margin:0 0 16px;font-size:20px;font-weight:700;">Welcome, ${name}!</p>
           <p style="margin:0 0 12px;">Thanks for joining ExamSaver. You're all set to turn your notes and past questions into quizzes that actually help you remember.</p>
           <p style="margin:0 0 4px;">Here's the fastest way to start:</p>
           <ul style="margin:0 0 8px;padding-left:20px;">
             <li style="margin-bottom:6px;">Type any topic and take a 2-minute quiz — no notes needed</li>
             <li style="margin-bottom:6px;">Upload your lecture notes when you have them, and quiz on those</li>
             <li style="margin-bottom:6px;">Review with spaced repetition so it sticks</li>
           </ul>
           ${ctaButton("Take a 2-minute quiz", APP_URL)}
           <p style="margin:0;">Good luck with your studying — we're rooting for you.</p>`,
        ),
      };

    case "followup_1":
      if (context.activated) {
        return {
          subject: "Nice start — here's the next step 📚",
          html: layout(
            `<p style="margin:0 0 16px;font-size:20px;font-weight:700;">Good going, ${name}!</p>
             <p style="margin:0 0 12px;">You've already finished your first session. The next step is the one that makes the biggest difference: upload your own lecture notes, so every quiz comes straight from what you'll be examined on.</p>
             <p style="margin:0 0 12px;">A few minutes a day beats a long cram. Come back tomorrow and your streak keeps growing.</p>
             ${ctaButton("Upload your notes", APP_URL)}
             <p style="margin:0;">Stuck on anything? Just reply to this email.</p>`,
          ),
        };
      }
      return {
        subject: "Your first quiz takes 2 minutes 📚",
        html: layout(
          `<p style="margin:0 0 16px;font-size:20px;font-weight:700;">Hey ${name}, ready to dive in?</p>
           <p style="margin:0 0 12px;">You don't need notes to get started. ${firstQuizPrompt(context.subject)} ExamSaver builds you a 5-question quiz on the spot.</p>
           <p style="margin:0 0 12px;">Students who quiz themselves regularly remember far more than those who just re-read. Two minutes today starts your streak.</p>
           ${ctaButton("Take a 2-minute quiz", APP_URL)}
           <p style="margin:0;">Stuck on anything? Just reply to this email.</p>`,
        ),
      };

    case "followup_2":
      return {
        subject: "Build a study streak that sticks 🔥",
        html: layout(
          `<p style="margin:0 0 16px;font-size:20px;font-weight:700;">One week in, ${name}!</p>
           <p style="margin:0 0 12px;">The secret to remembering more isn't cramming — it's showing up a little every day. ExamSaver's streaks and spaced-repetition reviews are built to make that easy.</p>
           <p style="margin:0 0 12px;">Come back today, review your due cards, and keep your streak alive.</p>
           ${ctaButton("Continue studying", APP_URL)}
           <p style="margin:0;">You've got this. 💪</p>`,
        ),
      };
  }
}
