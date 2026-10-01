export type CampaignTemplate = {
  id: "reengagement" | "welcome" | "update";
  name: string;
  eyebrow: string;
  description: string;
  subject: string;
  fromName: string;
  html: string;
};

export type GeneratedCampaignContent = {
  subject: string;
  fromName: string;
  preheader: string;
  eyebrow: string;
  headline: string;
  intro: string;
  highlight: string;
  steps: [string, string, string];
  cta: string;
  closing: string;
};

type TemplateContent = Omit<GeneratedCampaignContent, "subject" | "fromName">;

function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, (character) => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#039;",
  }[character] as string));
}

// Deliberately image-free: the email still looks polished when inboxes block
// remote content. Tables and inline styles keep the layout reliable in Gmail
// and Outlook as well as modern clients.
function renderTemplate(content: TemplateContent): string {
  return `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>ExamSaver</title>
  </head>
  <body style="margin:0;padding:0;background:#f1f4fb;color:#1a1d3d;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;">
    <div style="display:none;max-height:0;overflow:hidden;opacity:0;color:transparent;">${content.preheader}&nbsp;&zwnj;&nbsp;&zwnj;&nbsp;&zwnj;&nbsp;&zwnj;</div>
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#f1f4fb;">
      <tr>
        <td align="center" style="padding:32px 12px 44px;">
          <table role="presentation" width="600" cellpadding="0" cellspacing="0" border="0" style="width:600px;max-width:600px;background:#ffffff;border-radius:24px;overflow:hidden;box-shadow:0 18px 50px rgba(38,43,126,.13);">
            <tr>
              <td style="padding:28px 36px;background:linear-gradient(135deg,#20245f 0%,#343aa1 58%,#4b50c8 100%);">
                <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
                  <tr>
                    <td style="color:#ffffff;font-size:22px;font-weight:800;letter-spacing:-.5px;">Exam<span style="color:#5cf0d2;">Saver</span></td>
                    <td align="right"><span style="display:inline-block;border:1px solid rgba(255,255,255,.28);border-radius:999px;padding:7px 11px;color:#d9dcff;font-size:11px;font-weight:700;letter-spacing:.8px;text-transform:uppercase;">Study better</span></td>
                  </tr>
                </table>
              </td>
            </tr>
            <tr>
              <td style="padding:42px 36px 18px;">
                <p style="margin:0 0 12px;color:#4b50c8;font-size:12px;font-weight:800;letter-spacing:1.4px;text-transform:uppercase;">${content.eyebrow}</p>
                <h1 style="margin:0;color:#1a1d3d;font-size:31px;line-height:1.18;letter-spacing:-1px;">${content.headline}</h1>
                <p style="margin:20px 0 0;color:#555a78;font-size:16px;line-height:1.65;">${content.intro}</p>
              </td>
            </tr>
            <tr>
              <td style="padding:18px 36px 8px;">
                <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#eefcf9;border:1px solid #c6f5ea;border-radius:16px;">
                  <tr>
                    <td style="padding:18px 20px;color:#215e58;font-size:15px;font-weight:650;line-height:1.55;">✦&nbsp;&nbsp;${content.highlight}</td>
                  </tr>
                </table>
              </td>
            </tr>
            <tr>
              <td style="padding:24px 36px 12px;">
                <p style="margin:0 0 13px;color:#1a1d3d;font-size:14px;font-weight:800;">Your next three steps</p>
                <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
                  <tr>
                    <td valign="top" style="width:32px;padding:0 10px 14px 0;"><span style="display:inline-block;width:25px;height:25px;border-radius:50%;background:#e9eafe;color:#363ba2;font-size:12px;font-weight:800;line-height:25px;text-align:center;">1</span></td>
                    <td style="padding:3px 0 14px;color:#555a78;font-size:14px;line-height:1.5;">${content.steps[0]}</td>
                  </tr>
                  <tr>
                    <td valign="top" style="width:32px;padding:0 10px 14px 0;"><span style="display:inline-block;width:25px;height:25px;border-radius:50%;background:#e9eafe;color:#363ba2;font-size:12px;font-weight:800;line-height:25px;text-align:center;">2</span></td>
                    <td style="padding:3px 0 14px;color:#555a78;font-size:14px;line-height:1.5;">${content.steps[1]}</td>
                  </tr>
                  <tr>
                    <td valign="top" style="width:32px;padding:0 10px 0 0;"><span style="display:inline-block;width:25px;height:25px;border-radius:50%;background:#e9eafe;color:#363ba2;font-size:12px;font-weight:800;line-height:25px;text-align:center;">3</span></td>
                    <td style="padding:3px 0 0;color:#555a78;font-size:14px;line-height:1.5;">${content.steps[2]}</td>
                  </tr>
                </table>
              </td>
            </tr>
            <tr>
              <td style="padding:30px 36px 18px;">
                <a href="https://app.examsaverapp.com" style="display:inline-block;background:#2d3186;border-radius:12px;padding:15px 23px;color:#ffffff;font-size:15px;font-weight:800;text-decoration:none;">${content.cta}&nbsp; →</a>
              </td>
            </tr>
            <tr>
              <td style="padding:0 36px 34px;color:#747995;font-size:13px;line-height:1.6;">${content.closing}<br><br><strong style="color:#31365e;">Tomi</strong><br>ExamSaver</td>
            </tr>
            <tr>
              <td style="padding:22px 36px;background:#f7f8fc;color:#858aa5;font-size:11px;line-height:1.6;">You are receiving this email because you have an ExamSaver account.<br><a href="{{unsubscribe_url}}" style="color:#666d91;text-decoration:underline;">Unsubscribe from campaign emails</a></td>
            </tr>
          </table>
        </td>
      </tr>
    </table>
  </body>
</html>`;
}

/** Turns AI-written copy into the exact same email shell as the starter templates. */
export function createCampaignHtml(content: GeneratedCampaignContent): string {
  return renderTemplate({
    preheader: escapeHtml(content.preheader),
    eyebrow: escapeHtml(content.eyebrow),
    headline: escapeHtml(content.headline),
    intro: escapeHtml(content.intro),
    highlight: escapeHtml(content.highlight),
    steps: content.steps.map(escapeHtml) as [string, string, string],
    cta: escapeHtml(content.cta),
    closing: escapeHtml(content.closing),
  });
}

export const CAMPAIGN_TEMPLATES: CampaignTemplate[] = [
  {
    id: "reengagement",
    name: "Come back to studying",
    eyebrow: "Re-engagement",
    description: "A warm, focused nudge for inactive learners.",
    subject: "Your next study win is waiting ✨",
    fromName: "Tomi from ExamSaver",
    html: renderTemplate({
      preheader: "Five focused minutes can restart your momentum.",
      eyebrow: "Your study space is ready",
      headline: "Pick up right where you left off.",
      intro: "No guilt trip. Just a calmer way to get one useful thing done today — whether you have five minutes or a full study session.",
      highlight: "Your materials, practice tools and saved progress are still waiting for you in ExamSaver.",
      steps: ["Open ExamSaver and choose one topic that feels manageable.", "Take a short quiz or review a few flashcards.", "Leave with one small win — momentum follows action."],
      cta: "Continue studying",
      closing: "You do not need to catch up all at once. Start small, and let today count.",
    }),
  },
  {
    id: "welcome",
    name: "Finish your first session",
    eyebrow: "New learner",
    description: "Guide new accounts to their first useful study session.",
    subject: "Your ExamSaver study plan is ready",
    fromName: "Tomi from ExamSaver",
    html: renderTemplate({
      preheader: "Your first focused study session can start today.",
      eyebrow: "Welcome to ExamSaver",
      headline: "Let’s make your first session easy.",
      intro: "ExamSaver is built to help you study with less friction: organise your material, practise actively, and see what to review next.",
      highlight: "You do not need a perfect timetable. One topic and one short session is enough to begin.",
      steps: ["Open the app and pick the subject you want to improve.", "Upload a note or start a quick topic quiz.", "Use the result to decide what deserves your next study block."],
      cta: "Start my first session",
      closing: "We’re glad you’re here. Your future self will thank you for starting before you feel fully ready.",
    }),
  },
  {
    id: "update",
    name: "Product update",
    eyebrow: "What’s new",
    description: "Share a feature, improvement, or study tip with your community.",
    subject: "A better way to make study time count",
    fromName: "ExamSaver",
    html: renderTemplate({
      preheader: "A small update designed to make your next session smoother.",
      eyebrow: "A note from ExamSaver",
      headline: "Your study time should work harder for you.",
      intro: "We keep improving ExamSaver so you can spend less time setting up and more time actually learning. Here is a simple way to make the most of your next session.",
      highlight: "Try one focused activity today, then use what you learn to choose the next one.",
      steps: ["Choose the topic that is most likely to appear in your next exam.", "Practise actively instead of only rereading your notes.", "Review the weak spots while the feedback is fresh."],
      cta: "Open ExamSaver",
      closing: "Thanks for building better study habits with us. We’re always making the experience more useful for you.",
    }),
  },
];
