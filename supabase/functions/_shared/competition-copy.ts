/**
 * Copy for competition lifecycle messages — the push variants and the email
 * variants of the same four announcements.
 *
 * Mirrors notification-copy.ts (push) and lifecycle-email-copy.ts (email); the
 * two live together here because each announcement's push and email say the
 * same thing in two lengths, and drifting them apart is how a "results are
 * out" email ends up promising something the push didn't.
 *
 * Every email template MUST contain the literal "{{unsubscribe_url}}"
 * placeholder — sendEmailBatch personalises it and the send would otherwise go
 * out with a dead unsubscribe link.
 */

export type CompetitionNotificationKind =
  | "invite"
  | "starting_soon"
  | "live"
  | "results";

export type PushCopy = {
  title: string;
  body: string;
};

export type EmailCopy = {
  subject: string;
  html: string;
};

export type CompetitionContext = {
  title: string;
  orgName: string;
  inviteCode: string | null;
  startsAt: string | null;
  durationSeconds: number;
  questionCount: number;
};

export type ResultContext = {
  correct: number;
  total: number;
  percent: number;
  rank: number | null;
  fieldSize: number;
};

const APP_URL = "https://app.examsaverapp.com";

export function escapeHtml(value: string): string {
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

/** "Tue 14 Oct, 09:00 WAT" — West Africa Time, where the users are. */
export function formatStart(startsAt: string | null): string {
  if (!startsAt) return "soon";
  const date = new Date(startsAt);
  if (Number.isNaN(date.getTime())) return "soon";
  return `${
    date.toLocaleString("en-GB", {
      weekday: "short",
      day: "numeric",
      month: "short",
      hour: "2-digit",
      minute: "2-digit",
      timeZone: "Africa/Lagos",
    })
  } WAT`;
}

export function formatDuration(seconds: number): string {
  const minutes = Math.round(seconds / 60);
  if (minutes < 60) return `${minutes} minutes`;
  const hours = Math.floor(minutes / 60);
  const rest = minutes % 60;
  return rest ? `${hours}h ${rest}m` : `${hours} hour${hours === 1 ? "" : "s"}`;
}

// ── Push ─────────────────────────────────────────────────────────────────────

export function competitionPushCopy(
  kind: CompetitionNotificationKind,
  ctx: CompetitionContext,
  result?: ResultContext,
): PushCopy {
  switch (kind) {
    case "invite":
      return {
        title: `${ctx.orgName} invited you to a quiz`,
        body: ctx.inviteCode
          ? `"${ctx.title}" — join with code ${ctx.inviteCode}.`
          : `"${ctx.title}" — tap to join.`,
      };

    case "starting_soon":
      return {
        title: "Starts in about an hour ⏰",
        body: `"${ctx.title}" begins ${formatStart(ctx.startsAt)}. Be ready.`,
      };

    case "live":
      return {
        title: "It's live! 🚦",
        body: `"${ctx.title}" has started — ${ctx.questionCount} questions, ${
          formatDuration(ctx.durationSeconds)
        }. Go.`,
      };

    case "results":
      if (result) {
        const place = result.rank ? ` — #${result.rank} of ${result.fieldSize}` : "";
        return {
          title: "Results are out 🏁",
          body: `You scored ${result.correct}/${result.total} (${result.percent}%) in "${ctx.title}"${place}.`,
        };
      }
      return {
        title: "Results are out 🏁",
        body: `The leaderboard for "${ctx.title}" is live. See where you placed.`,
      };
  }
}

// ── Email ────────────────────────────────────────────────────────────────────

function layout(orgName: string, bodyHtml: string): string {
  return `<!DOCTYPE html>
<html>
  <body style="margin:0;padding:0;background:#f3f4f6;">
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f3f4f6;padding:24px 0;">
      <tr>
        <td align="center">
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:16px;overflow:hidden;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;">
            <tr>
              <td style="background:#2D3186;padding:24px 32px;">
                <span style="color:#ffffff;font-size:20px;font-weight:700;letter-spacing:-0.01em;">ExamSaver</span>
                <span style="color:#00E5CC;font-size:13px;font-weight:600;margin-left:10px;">${
    escapeHtml(orgName)
  }</span>
              </td>
            </tr>
            <tr>
              <td style="padding:32px;color:#111827;font-size:15px;line-height:1.6;">
                ${bodyHtml}
              </td>
            </tr>
            <tr>
              <td style="padding:0 32px 28px;color:#9ca3af;font-size:12px;line-height:1.5;">
                You're receiving this because ${
    escapeHtml(orgName)
  } invited you to a competition on ExamSaver.<br />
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

function button(label: string, href: string): string {
  return `<table role="presentation" cellpadding="0" cellspacing="0" style="margin:24px 0;">
    <tr><td style="background:#2D3186;border-radius:12px;">
      <a href="${href}" style="display:inline-block;padding:13px 26px;color:#ffffff;font-size:15px;font-weight:600;text-decoration:none;">${label}</a>
    </td></tr>
  </table>`;
}

function detailRow(label: string, value: string): string {
  return `<tr>
    <td style="padding:7px 0;color:#6b7280;font-size:13px;width:120px;">${label}</td>
    <td style="padding:7px 0;color:#111827;font-size:14px;font-weight:600;">${value}</td>
  </tr>`;
}

function detailTable(ctx: CompetitionContext): string {
  const rows = [
    detailRow("Competition", escapeHtml(ctx.title)),
    ctx.startsAt ? detailRow("Starts", formatStart(ctx.startsAt)) : "",
    detailRow("Questions", String(ctx.questionCount)),
    detailRow("Time limit", formatDuration(ctx.durationSeconds)),
    ctx.inviteCode
      ? detailRow(
        "Join code",
        `<span style="font-family:ui-monospace,SFMono-Regular,Menlo,monospace;letter-spacing:0.08em;background:#f3f4f6;padding:3px 8px;border-radius:6px;">${
          escapeHtml(ctx.inviteCode)
        }</span>`,
      )
      : "",
  ].join("");

  return `<table role="presentation" cellpadding="0" cellspacing="0" width="100%" style="margin:20px 0;border-top:1px solid #e5e7eb;border-bottom:1px solid #e5e7eb;">${rows}</table>`;
}

export function competitionEmailCopy(
  kind: CompetitionNotificationKind,
  ctx: CompetitionContext,
  displayName: string | null,
  result?: ResultContext,
): EmailCopy {
  const name = escapeHtml(firstName(displayName));
  const title = escapeHtml(ctx.title);
  const org = escapeHtml(ctx.orgName);

  switch (kind) {
    case "invite":
      return {
        subject: `${ctx.orgName} invited you to "${ctx.title}"`,
        html: layout(
          ctx.orgName,
          `<p style="margin:0 0 12px;font-size:20px;font-weight:700;">You're invited 🎓</p>
           <p style="margin:0 0 4px;">Hi ${name},</p>
           <p style="margin:0;">${org} has set up a quiz competition for you on ExamSaver. Here are the details:</p>
           ${detailTable(ctx)}
           ${button("Join the competition", `${APP_URL}/competitions`)}
           <p style="margin:0;color:#6b7280;font-size:13px;">
             No account yet? Sign up with this email address and the competition will be waiting for you.
           </p>`,
        ),
      };

    case "starting_soon":
      return {
        subject: `Starting in an hour: ${ctx.title}`,
        html: layout(
          ctx.orgName,
          `<p style="margin:0 0 12px;font-size:20px;font-weight:700;">Starts in about an hour ⏰</p>
           <p style="margin:0 0 4px;">Hi ${name},</p>
           <p style="margin:0;">"${title}" opens ${
            formatStart(ctx.startsAt)
          }. Find a quiet spot and check your connection now — the timer doesn't pause.</p>
           ${detailTable(ctx)}
           ${button("Open ExamSaver", `${APP_URL}/competitions`)}`,
        ),
      };

    case "live":
      return {
        subject: `"${ctx.title}" is live now`,
        html: layout(
          ctx.orgName,
          `<p style="margin:0 0 12px;font-size:20px;font-weight:700;">It's live 🚦</p>
           <p style="margin:0 0 4px;">Hi ${name},</p>
           <p style="margin:0;">"${title}" has started. You have ${
            formatDuration(ctx.durationSeconds)
          } once you begin, so start when you're ready to finish in one sitting.</p>
           ${detailTable(ctx)}
           ${button("Start now", `${APP_URL}/competitions`)}`,
        ),
      };

    case "results": {
      const scoreBlock = result
        ? `<table role="presentation" cellpadding="0" cellspacing="0" width="100%" style="margin:22px 0;background:#f9fafb;border-radius:12px;">
             <tr>
               <td align="center" style="padding:22px;">
                 <div style="font-size:36px;font-weight:700;color:#2D3186;line-height:1;">${result.percent}%</div>
                 <div style="margin-top:6px;color:#6b7280;font-size:13px;">${result.correct} of ${result.total} correct</div>
                 ${
          result.rank
            ? `<div style="margin-top:10px;color:#111827;font-size:14px;font-weight:600;">Rank #${result.rank} of ${result.fieldSize}</div>`
            : ""
        }
               </td>
             </tr>
           </table>`
        : "";

      return {
        subject: `Your results: ${ctx.title}`,
        html: layout(
          ctx.orgName,
          `<p style="margin:0 0 12px;font-size:20px;font-weight:700;">Results are out 🏁</p>
           <p style="margin:0 0 4px;">Hi ${name},</p>
           <p style="margin:0;">"${title}" has ended and the leaderboard is final.</p>
           ${scoreBlock}
           ${button("See the leaderboard", `${APP_URL}/competitions`)}
           <p style="margin:0;color:#6b7280;font-size:13px;">
             Open the competition to review every question with its explanation.
           </p>`,
        ),
      };
    }
  }
}
