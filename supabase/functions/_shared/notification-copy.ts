const DAY_MS = 24 * 60 * 60 * 1000;

type CopyPair = {
  title: string;
  body: string;
};

const RECENTLY_AWAY: CopyPair[] = [
  {
    title: "We miss you 🥺",
    body: "Your flashcards are waiting. Come back!",
  },
  {
    title: "Hey, where are you? 👀",
    body: "It's been a couple of days. Your materials miss you.",
  },
  {
    title: "Still thinking about you 💭",
    body: "Your study sets are gathering dust. Just a few minutes?",
  },
];

const MID_AWAY: CopyPair[] = [
  {
    title: "Your brain wants to learn 🧠",
    body: "You were on a roll. Coming back today will feel good.",
  },
  {
    title: "We saved your spot 📚",
    body: "Your flashcards are right where you left them. Ready?",
  },
  {
    title: "It's been a few days 😔",
    body: "Don't let all that progress fade. Jump back in today.",
  },
];

const LONG_AWAY: CopyPair[] = [
  {
    title: "Still here for you 💙",
    body: "Life gets busy. Your materials are ready when you are.",
  },
  {
    title: "Your future self needs you 🎓",
    body: "Even five minutes a day can rebuild the habit.",
  },
  {
    title: "One session. That's all. 🚀",
    body: "You don't need to catch up. Just restart where you left off.",
  },
];

// ── Morning greeting copy ─────────────────────────────────────────────────────
// Rotated daily by index so each day feels fresh.

const MORNING_GREETINGS: CopyPair[] = [
  {
    title: "Good morning! ☀️",
    body: "You have the power to change your life — one study session at a time. Let's go!",
  },
  {
    title: "Rise and shine! 🌅",
    body: "The best version of you shows up every single day. Start today with a quick session.",
  },
  {
    title: "Hey, champion! 🏆",
    body: "Greatness is built daily. Spend a few minutes on ExamSaver and keep building yours.",
  },
  {
    title: "A new day, a new chance! 🚀",
    body: "You're one session away from being a little bit smarter. Open ExamSaver and make it count.",
  },
  {
    title: "You're amazing! 🌟",
    body: "Every minute you spend learning today is an investment in the life you want.",
  },
  {
    title: "Good morning! 💪",
    body: "The most successful students show up even on hard days. You've got this — let's study!",
  },
  {
    title: "You are the best! 🎓",
    body: "Seriously. Now prove it — open ExamSaver and knock out a quick study session.",
  },
];

/** Returns today's morning greeting, rotating through the pool by day-of-year. */
export function morningGreetingCopy(): CopyPair {
  const dayOfYear = Math.floor(
    (Date.now() - new Date(new Date().getFullYear(), 0, 0).getTime()) / DAY_MS,
  );
  return MORNING_GREETINGS[dayOfYear % MORNING_GREETINGS.length];
}

// ── Streak reminder copy ──────────────────────────────────────────────────────
// Sent in the evening to users with an active streak who haven't studied today.

export type StreakReminderCopy = {
  title: string;
  body: string;
};

export function streakReminderCopy(streakDays: number): StreakReminderCopy {
  const s = streakDays === 1 ? "1-day" : `${streakDays}-day`;

  const variants: StreakReminderCopy[] = [
    {
      title: `Your ${s} streak is at risk! 🔥`,
      body: "Complete a 5-min MCQ, flashcard review, or fill-in-blank to keep it alive.",
    },
    {
      title: `Don't lose your ${s} streak! ⚡`,
      body: "Jump into a quick quiz or flashcard session before midnight — takes 5 minutes.",
    },
    {
      title: `${streakDays} days strong — don't stop now! 🏆`,
      body: "You haven't studied yet today. A quick MCQ or fill-in-blank will save your streak.",
    },
    {
      title: `Your streak ends at midnight 🕛`,
      body: `${streakDays} days of work is on the line. Review some flashcards or do a quick quiz now.`,
    },
  ];

  return variants[streakDays % variants.length];
}

// ── Challenge outcome copy (sent to the challenger) ──────────────────────────

export function challengeExpiredCopy(opponentName: string, topic: string): CopyPair {
  return {
    title: "⏰ Challenge timed out",
    body: `${opponentName} didn't respond to your "${topic}" challenge in time.`,
  };
}

export function challengeDeclinedCopy(opponentName: string, topic: string): CopyPair {
  return {
    title: "Challenge declined",
    body: `${opponentName} passed on your "${topic}" challenge.`,
  };
}

export function challengeAcceptedCopy(opponentName: string, topic: string): CopyPair {
  return {
    title: `${opponentName} accepted your challenge!`,
    body: `The "${topic}" match is live. Tap to jump in now.`,
  };
}

// ── Due review reminder copy ──────────────────────────────────────────────────
// Sent when a user has spaced-repetition flashcards due for re-review.

export function dueReviewCopy(dueCount: number): CopyPair {
  const cards = dueCount === 1 ? "1 card" : `${dueCount} cards`;

  const variants: CopyPair[] = [
    {
      title: `${cards} ready for review 🧠`,
      body: "A quick review now locks it into long-term memory. Takes 2 minutes.",
    },
    {
      title: "Time to review! ⏳",
      body: `${cards} due right now — review while it's fresh to keep your memory sharp.`,
    },
    {
      title: "Don't forget what you learned 📌",
      body: `${cards} waiting for a quick review. A little now saves a lot of re-learning later.`,
    },
  ];

  return variants[dueCount % variants.length];
}

export function daysSince(dateLike: string): number {
  const then = new Date(dateLike).getTime();
  if (Number.isNaN(then)) {
    return 1;
  }
  return Math.max(1, Math.floor((Date.now() - then) / DAY_MS));
}

// ── Weekly progress digest (sent every Sunday) ───────────────────────────────

export function weeklyDigestCopy(
  cardsReviewed: number,
  streak: number,
  challengeWins: number,
): CopyPair {
  if (cardsReviewed > 0 || challengeWins > 0) {
    const parts: string[] = [];
    if (cardsReviewed > 0) {
      parts.push(`reviewed ${cardsReviewed} card${cardsReviewed === 1 ? "" : "s"}`);
    }
    if (streak > 0) {
      parts.push(`kept a ${streak}-day streak`);
    }
    if (challengeWins > 0) {
      parts.push(`won ${challengeWins} challenge${challengeWins === 1 ? "" : "s"}`);
    }
    const last = parts.pop()!;
    const summary = parts.length === 0 ? last : `${parts.join(", ")}, and ${last}`;
    return {
      title: "Your week in review 📊",
      body: `This week you ${summary}. Great work!`,
    };
  }

  // Inactive user — rotate re-engagement message by ISO week number
  const weekNum = Math.floor(Date.now() / (7 * DAY_MS));
  const pool: CopyPair[] = [
    {
      title: "A new week is here 🌅",
      body: "Start fresh — even a 5-minute session can build momentum.",
    },
    {
      title: "Your materials are waiting 📚",
      body: "Come back this week and review a few cards. You've got this!",
    },
    {
      title: "New week, fresh start 🚀",
      body: "Open ExamSaver today and rebuild your study habit.",
    },
  ];
  return pool[weekNum % pool.length];
}

export function missYouCopy(daysAway: number): CopyPair {
  const pool = daysAway <= 3
    ? RECENTLY_AWAY
    : daysAway <= 7
    ? MID_AWAY
    : LONG_AWAY;

  const index = Math.abs(daysAway) % pool.length;
  const picked = pool[index];

  if (daysAway > 3 && picked.title.includes("few days")) {
    return {
      title: `It's been ${daysAway} days... 😔`,
      body: "Don't let all your progress fade. Come back today.",
    };
  }

  return picked;
}
