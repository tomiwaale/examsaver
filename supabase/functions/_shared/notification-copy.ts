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

export function daysSince(dateLike: string): number {
  const then = new Date(dateLike).getTime();
  if (Number.isNaN(then)) {
    return 1;
  }
  return Math.max(1, Math.floor((Date.now() - then) / DAY_MS));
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
