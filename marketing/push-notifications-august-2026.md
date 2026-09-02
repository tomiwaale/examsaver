# Push Notification Copy — August 2026

Funny, self-aware notification copy in the register that works for study apps:
the app is a slightly needy character who wants something from you, knows it's
being annoying, and says so first.

All copy below is written against the **triggers that already exist** in
`supabase/functions/_shared/notification-copy.ts` — nothing here needs a new
cron or a new edge function. Slot names map 1:1 to the exported functions.

House spelling is British, matching the site: *practise*, *revision*, *analyse*.

---

## Why the reference notification works

> **duolingo** — *I'm not above begging 🙏*
> *I'll do anything to get you to practice*

Four things are doing the work, and they're worth copying deliberately:

| Move | What it does |
|---|---|
| **Self-aware desperation** | The app admits it's nagging *before* you can resent it for nagging. Disarms the annoyance. |
| **The app wants something** | Not "you should study" — "*I* want you to study." Guilt aimed at a relationship, not at your character. |
| **Two lines, no throat-clearing** | Title is the joke, body is the turn. No "Hey there!" preamble. |
| **Lowercase, unbranded** | Reads like a person texting, not a company announcing. |

The failure mode to avoid: **being mean about the user instead of pathetic about
yourself.** "You're falling behind" makes people delete the app. "We've lowered
our expectations, please meet them" makes people laugh and open it. Same
pressure, opposite target.

---

## Slot 1 — Morning greeting (daily, 08:00 UTC)

`morningGreetingCopy()` · currently 7 variants rotating on `dayOfYear % 7`,
so it repeats every week. Below is a full 31-day August calendar instead —
see [Implementation](#implementation-notes) for the lookup change that needs.

Dates and weekdays verified against `cal 8 2026` — August 2026 opens on a Saturday.

| # | Date | Day | Title | Body |
|---|------|-----|-------|------|
| 1 | Aug 1 | Sat | New month. Clean slate. 📅 | 31 days. You said you'd start early this time. We're holding you to it. |
| 2 | Aug 2 | Sun | It's Sunday, we're not judging 👀 | Okay, we're judging slightly. Ten minutes and we'll stop. |
| 3 | Aug 3 | Mon | Your notes are staring at you 📚 | They've been staring since Friday. Somebody has to blink. |
| 4 | Aug 4 | Tue | We've tried everything else 😐 | Guilt didn't work. Streaks didn't work. What if we just asked nicely? |
| 5 | Aug 5 | Wed | Your flashcards filed a complaint 📄 | Something about "abandonment". Review five and we'll make it go away. |
| 6 | Aug 6 | Thu | Statistically, you're free now ⏱️ | We ran the numbers. You have four minutes. We only need three. |
| 7 | Aug 7 | Fri | Friday. Be honest with us. 🫤 | You're not studying this weekend, are you? So do it now. Two minutes. |
| 8 | Aug 8 | Sat | Nobody's watching. Except us. 👁️ | We can see the app sitting there unopened. We're very normal about it. |
| 9 | Aug 9 | Sun | Sunday reset 🔄 | Whatever last week was, it's over. Open one set. That's the whole ask. |
| 10 | Aug 10 | Mon | Week two. Still here. Still asking 🫡 | Your notes haven't moved. We checked. Twice. |
| 11 | Aug 11 | Tue | Quick question 🤨 | Do you want to pass, or do you want to scroll? Right now you can pick one. |
| 12 | Aug 12 | Wed | Midweek. Midpoint. Mid effort? 📉 | Harsh, we know. Prove us wrong in five minutes. |
| 13 | Aug 13 | Thu | We already made you a quiz 📝 | Took us four seconds. Takes you three minutes. Seems like a fair split. |
| 14 | Aug 14 | Fri | Beat the weekend to it 🏃 | Revise now, enjoy the weekend guilt-free. That's the whole deal. |
| 15 | Aug 15 | Sat | Halfway through August 🌗 | Sixteen days left. Still enough to turn this around. Barely. |
| 16 | Aug 16 | Sun | A gentle Sunday reminder ☕ | Exams don't care that it's Sunday. But we'll keep this to five minutes. |
| 17 | Aug 17 | Mon | Your future self called 📞 | They're sitting the exam. They sound stressed. They blame you. |
| 18 | Aug 18 | Tue | We'll do the boring part 🤖 | Upload the PDF, we'll build the cards. You just press the button. |
| 19 | Aug 19 | Wed | Not to alarm you 😬 | But the semester is moving whether you open this app or not. |
| 20 | Aug 20 | Thu | Five minutes. That's it. ⏳ | We have lowered our expectations. Please meet them. |
| 21 | Aug 21 | Fri | It's Friday, so we'll be brief 🎯 | Ten cards. Go. We'll leave you alone all weekend. |
| 22 | Aug 22 | Sat | The cards are still here 🃏 | Patient. Loyal. Slightly resentful. |
| 23 | Aug 23 | Sun | One week left in August ⏰ | Whatever you meant to start this month — this is the week to start it. |
| 24 | Aug 24 | Mon | Final week energy 🔥 | Eight days to make August count. Start with one study set. |
| 25 | Aug 25 | Tue | We'll say the quiet part 🫣 | Cramming in September starts with skipping today. So don't skip today. |
| 26 | Aug 26 | Wed | Your notes are ready. Are you? 📂 | Flashcards, quizzes and a summary. Already built. Just sitting there. |
| 27 | Aug 27 | Thu | Four days left in August 📆 | Enough time to build a habit. Not enough to keep postponing one. |
| 28 | Aug 28 | Fri | Last Friday of the month 🍂 | Finish it properly. One session and August counts as a win. |
| 29 | Aug 29 | Sat | Two days left. No pressure. 🙃 | That was a lie. There is pressure. Please open the app. |
| 30 | Aug 30 | Sun | Tomorrow ends the month 🌙 | We're not asking for much. Just don't let August finish on zero. |
| 31 | Aug 31 | Mon | Last day of August 🏁 | Close it out with one session. September you will be so relieved. |

---

## Slot 2 — Streak at risk (daily, 18:00 UTC)

`streakReminderCopy(streakDays)` · `{n}` = streak length. Rotates on `streakDays % 4`.

| Title | Body |
|---|---|
| Your {n}-day streak is in danger 🔥 | You've done harder things than a five-minute quiz. Probably today, even. |
| {n} days. Gone at midnight. 🕛 | We're not being dramatic, that's just how midnight works. |
| Please don't make us watch this 😩 | {n} days of work, one skipped evening. Five minutes fixes it. |
| Streak status: critical 🚨 | One quiz. One flashcard round. Anything. We are not picky tonight. |

## Slot 3 — Due reviews (daily, 13:00 UTC)

`dueReviewCopy(dueCount)` · `{cards}` = "1 card" / "N cards". Rotates on `dueCount % 3`.

| Title | Body |
|---|---|
| {cards} about to be forgotten 🧠 | Your brain has these scheduled for deletion. Two minutes overrides it. |
| {cards} due. Right now. ⏳ | Review while it's fresh, or relearn from scratch later. Your call. |
| Memory maintenance time 🔧 | {cards} ready. This is the cheap version of revision — take it. |

## Slot 4 — Re-engagement (daily, 16:00 UTC)

`missYouCopy(daysAway)` · three tiers, already banded in the code.
**The tone must soften as absence grows** — a joke that lands on day 2 reads as
nagging on day 20, when the likeliest reason someone stopped is that life got hard.

**`RECENTLY_AWAY` — 1–3 days** (playful, they're still in the habit)

| Title | Body |
|---|---|
| It's been two days 👀 | Not that we're counting. We're counting. |
| Everything alright? 🥺 | Your flashcards are fine. They just keep asking about you. |
| We noticed 😐 | You made a study set and vanished. A classic of the genre. |

**`MID_AWAY` — 4–7 days** (one last joke, then the door stays open)

| Title | Body |
|---|---|
| A week is how habits die 💀 | Dramatic? Yes. Wrong? Unfortunately not. Five minutes restarts it. |
| We kept your spot 📚 | Nobody took it. Nobody could. It's your spot. |
| Be honest, you forgot about us 😔 | That's fair. We're used to it. (We're not.) Come back? |

**`LONG_AWAY` — 8+ days** (drop the bit entirely — warm and no guilt)

| Title | Body |
|---|---|
| No guilt, genuinely 💙 | Life gets busy. Your materials are exactly where you left them. |
| You don't have to catch up 🚀 | Just start again. One set, today. That's the whole thing. |
| Still here whenever you are 🎓 | No streak to rebuild, no lecture. Just press start. |

## Slot 5 — Weekly digest (Sundays, 10:00 UTC)

`weeklyDigestCopy(cardsReviewed, streak, challengeWins)`

**Active** — `{summary}` is the existing generated phrase:

| Title | Body |
|---|---|
| Your week, receipts included 📊 | You {summary}. Genuinely good work. |

**Inactive** — rotates weekly:

| Title | Body |
|---|---|
| Your week in review: 📊 | Nothing. It was nothing. Let's fix that this week. |
| A blank week 📭 | No shame in it. But two blank weeks is a pattern, so — this week? |
| New week, fresh start 🚀 | Last week is unrecoverable. This one isn't. Open one set. |

## Slot 6 — Challenges (event-driven)

`challengeAcceptedCopy` / `challengeDeclinedCopy` / `challengeExpiredCopy`.
Competitive banter — the funniest slot, because a real friend's name is in it.

| Event | Title | Body |
|---|---|---|
| Accepted | {name} accepted. It's on. ⚔️ | The "{topic}" match is live. Try not to embarrass yourself. |
| Declined | {name} passed 😬 | They said no to "{topic}". Interpret that however you like. |
| Expired | {name} ghosted your challenge ⏰ | "{topic}" timed out. Their loss. Probably fear. |

---

## Guardrails

**Never use this voice for:** payment failures, subscription lapses, account
security, password resets, data deletion, or exam-day/results messaging. Those
stay plain and factual. A joke attached to someone's money or their account
access reads as incompetence, not personality.

**Don't punch down.** Aim the guilt at the app's neediness, never at the user's
intelligence, discipline, or worth. "We've lowered our expectations" is funny.
"You're falling behind your coursemates" is not — it's the message someone reads
at 1am while already panicking.

**The 3am test.** Every line gets read by someone stressed, tired, and behind.
If a line would sting in that state, it isn't shippable. Slot 4's `LONG_AWAY`
tier exists precisely because that's when the odds of a hard reason are highest.

**Rotation.** Never repeat a line within 14 days. Slots 2, 3 and 5 rotate on a
value that correlates with user state (`streakDays`, `dueCount`), so a user
parked at the same streak length sees the same line repeatedly — mix in a date
component if that shows up in the data.

---

## Two scheduling issues to fix before shipping this

Both are pre-existing and orthogonal to the copy, but funnier copy makes them
more visible, not less.

### 1. Up to four pushes can land on one user in one day

The four daily crons don't know about each other:

| Time (UTC) | Job | Sent to |
|---|---|---|
| 08:00 | `send-morning-greeting` | everyone |
| 13:00 | `send-due-review-reminders` | anyone with cards due |
| 16:00 | `send-reengagement-notifications` | anyone away 1+ days |
| 18:00 | `send-streak-reminders` | anyone with a live streak, unstudied today |

A lapsed user with due cards and a streak qualifies for **all four**. Four
notifications in ten hours is an uninstall, no matter how good the writing.
Worth a shared daily cap (suggest 2) with a priority order —
streak-at-risk > due reviews > re-engagement > morning greeting.

### 2. The crons fire in UTC, but the copy says "morning"

`send-morning-greeting` runs at `0 8 * * *` UTC. That's 09:00 in Lagos — fine —
but 04:00 in New York and 01:00 in Los Angeles. The site markets to "students
worldwide", so anyone outside West Africa gets the cheerful morning greeting in
the middle of the night. Same applies to the 18:00 UTC streak reminder.

Fix is to bucket sends by the user's stored timezone (or infer from locale) and
target local 08:00 / 18:00.

---

## Implementation notes

Copy lives in [`supabase/functions/_shared/notification-copy.ts`](../supabase/functions/_shared/notification-copy.ts).
Slots 2–6 are drop-in replacements for the existing string pools — same
signatures, same interpolation.

**Slot 1 needs one change.** `morningGreetingCopy()` currently does:

```ts
return MORNING_GREETINGS[dayOfYear % MORNING_GREETINGS.length];
```

With 31 dated entries, modulo won't land the right line on the right date. It
needs a date-keyed lookup with the current pool as the year-round fallback:

```ts
// Date-specific campaigns, keyed "MM-DD". Falls back to the evergreen rotation.
const DATED_GREETINGS: Record<string, CopyPair> = {
  "08-01": { title: "New month. Clean slate. 📅", body: "31 days. You said you'd start early this time. We're holding you to it." },
  // ... through 08-31
};

export function morningGreetingCopy(): CopyPair {
  const now = new Date();
  const key = `${String(now.getMonth() + 1).padStart(2, "0")}-${String(now.getDate()).padStart(2, "0")}`;
  const dated = DATED_GREETINGS[key];
  if (dated) return dated;

  const dayOfYear = Math.floor((Date.now() - new Date(now.getFullYear(), 0, 0).getTime()) / DAY_MS);
  return MORNING_GREETINGS[dayOfYear % MORNING_GREETINGS.length];
}
```

Note this keys on **server time**, which is the same UTC-vs-local problem as
above — a user in Lagos at 00:30 on Aug 2 would still be on the Aug 1 line.
Acceptable for a greeting; not acceptable if a line ever references "today"
in a time-sensitive way.

**Length limits.** Titles are kept ≤ 40 characters and bodies ≤ 120 so nothing
truncates on a locked Android screen, which is the tightest common target.
Anything longer gets cut with an ellipsis — and a punchline in the cut half is
a wasted send.

**Worth A/B testing** before rolling the voice out to everyone: run the new
Slot 1 against the current earnest pool for a week and compare open rate *and*
notification-disable rate. The second number is the one that matters — this
voice trades politeness for attention, and you want to know the exchange rate.
