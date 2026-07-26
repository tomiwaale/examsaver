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

export function lifecycleEmail(step: LifecycleStep, displayName: string | null): LifecycleEmail {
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
             <li style="margin-bottom:6px;">Upload a document or paste your notes</li>
             <li style="margin-bottom:6px;">Let ExamSaver generate a quiz for you</li>
             <li style="margin-bottom:6px;">Review with spaced repetition so it sticks</li>
           </ul>
           ${ctaButton("Create your first quiz", APP_URL)}
           <p style="margin:0;">Good luck with your studying — we're rooting for you.</p>`,
        ),
      };

    case "followup_1":
      return {
        subject: "Your first quiz is waiting 📚",
        html: layout(
          `<p style="margin:0 0 16px;font-size:20px;font-weight:700;">Hey ${name}, ready to dive in?</p>
           <p style="margin:0 0 12px;">A few days in — have you created your first quiz yet? It takes under a minute: upload any material and ExamSaver does the rest.</p>
           <p style="margin:0 0 12px;">Students who quiz themselves regularly remember far more than those who just re-read. Even 10 minutes a day adds up fast.</p>
           ${ctaButton("Start a quiz now", APP_URL)}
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
