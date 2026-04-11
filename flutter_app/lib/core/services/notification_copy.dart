import 'dart:math';

// ─────────────────────────────────────────────────────────────────────────────
// NotificationCopy
//
// Emotional, Duolingo-style message pools for each notification type.
// Call pick() to get a random message so users never see the same string twice.
// ─────────────────────────────────────────────────────────────────────────────

class NotificationCopy {
  NotificationCopy._();

  static final _rng = Random();

  // ── Daily reminder ─────────────────────────────────────────────────────────
  static ({String title, String body}) dailyReminder(
    int streak, {
    int dueCards = 0,
    String? materialTitle,
  }) {
    // Personalised copy when we know exactly what's due
    if (dueCards > 0) {
      final subject = materialTitle ?? 'your deck';
      final minutes = (dueCards / 6).ceil().clamp(3, 20);
      final pairs = [
        (title: '$dueCards ${dueCards == 1 ? 'card' : 'cards'} due today', body: "Open $subject and clear your queue in about $minutes min."),
        (title: 'Your queue is waiting', body: "$dueCards ${dueCards == 1 ? 'card' : 'cards'} due in $subject — $minutes min to clear it."),
        (title: 'Time to review', body: "You're $minutes min away from clearing today's $subject queue."),
      ];
      final picked = pairs[_rng.nextInt(pairs.length)];
      return (title: picked.title, body: picked.body);
    }

    final pairs = streak > 0
        ? [
            (title: 'Time to study! 🔥', body: 'Your $streak-day streak is waiting for you.'),
            (title: 'Keep it going!', body: "Don't let that $streak-day streak fade. Let's go!"),
            (title: 'Your brain misses you 📚', body: 'Just a few minutes keeps your $streak-day streak alive.'),
            (title: 'Study time!', body: "$streak days strong. Don't stop now 💪"),
          ]
        : [
            (title: 'Ready to learn? 🚀', body: 'Start your streak today — every expert was once a beginner.'),
            (title: 'Your flashcards await 📖', body: "A few minutes of studying goes a long way. Let's start!"),
            (title: 'Build the habit 🧠', body: "Study a little each day and you'll surprise yourself."),
          ];

    final picked = pairs[_rng.nextInt(pairs.length)];
    return (title: picked.title, body: picked.body);
  }

  // ── Streak at risk ─────────────────────────────────────────────────────────
  static ({String title, String body}) streakAtRisk(
    int streak, {
    int dueCards = 0,
    String? materialTitle,
  }) {
    // Personalised copy when we know what's due
    if (dueCards > 0) {
      final subject = materialTitle ?? 'your deck';
      final minutes = (dueCards / 6).ceil().clamp(3, 20);
      final pairs = [
        (title: '$dueCards ${dueCards == 1 ? 'card' : 'cards'} still due today', body: "Don't sleep on $subject — $minutes min keeps your streak alive."),
        (title: "Don't break the chain! ⛓️", body: "$dueCards cards waiting in $subject. Clear them before midnight."),
        (title: 'Quick $minutes-min session?', body: "$dueCards ${dueCards == 1 ? 'card' : 'cards'} left in $subject. Your $streak-day streak is on the line."),
      ];
      final picked = pairs[_rng.nextInt(pairs.length)];
      return (title: picked.title, body: picked.body);
    }

    final pairs = [
      (title: 'Nooo! 😭', body: 'Your $streak-day streak is about to disappear. Study now!'),
      (title: 'Last chance! 🔥', body: "$streak days. Don't let it end tonight."),
      (title: 'Your streak is in danger 💔', body: 'Quick — a few minutes is all it takes to save it.'),
      (title: "Don't break the chain! ⛓️", body: "You've studied $streak days in a row. Tonight matters."),
      (title: 'Almost midnight... ⏰', body: "Your $streak-day streak won't survive the night without you."),
    ];

    final picked = pairs[_rng.nextInt(pairs.length)];
    return (title: picked.title, body: picked.body);
  }

  // ── Streak milestone ───────────────────────────────────────────────────────
  static ({String title, String body}) streakMilestone(int days) {
    final pairs = [
      (title: '$days days! You\'re on fire 🔥🏆', body: 'That\'s incredible consistency. Keep it burning!'),
      (title: '$days day streak! 🎉', body: "You're building something special. Don't stop!"),
      (title: 'Wow — $days days straight! 🌟', body: 'Most people quit. You didn\'t. That means everything.'),
      (title: '$days days of pure dedication 💪', body: 'You should be proud of yourself. Seriously.'),
    ];

    final picked = pairs[_rng.nextInt(pairs.length)];
    return (title: picked.title, body: picked.body);
  }

  // ── Streak lost ────────────────────────────────────────────────────────────
  static ({String title, String body}) streakLost(int previousStreak) {
    final pairs = previousStreak > 7
        ? [
            (title: 'Your streak ended 💔', body: "$previousStreak days of hard work. It's not lost — come back today."),
            (title: 'We lost you... 😔', body: "Your $previousStreak-day streak is gone, but your knowledge isn't. Start fresh."),
            (title: 'The streak broke 💔', body: "It happens. $previousStreak days is still something to be proud of. Begin again?"),
          ]
        : [
            (title: 'Streak gone 😔', body: 'No worries — today is a fresh start. Build it back up!'),
            (title: 'Oops! 😅', body: "You missed a day. That's okay — start a new streak right now."),
            (title: "Let's try again 💪", body: 'Every streak starts with a single day. Today is that day.'),
          ];

    final picked = pairs[_rng.nextInt(pairs.length)];
    return (title: picked.title, body: picked.body);
  }

  // ── We miss you (re-engagement) ────────────────────────────────────────────
  static ({String title, String body}) missYou(int daysAway) {
    final List<({String title, String body})> pairs;

    if (daysAway <= 3) {
      pairs = [
        (title: 'We miss you 🥺', body: 'Your flashcards are waiting. Come back!'),
        (title: 'Hey, where are you? 👀', body: "It's been a couple of days. Your materials miss you."),
        (title: 'Still thinking about you 💭', body: 'Your study sets are gathering dust. Just a few minutes?'),
      ];
    } else if (daysAway <= 7) {
      pairs = [
        (title: "It's been $daysAway days... 😔", body: "Don't let all your progress fade. Come back today."),
        (title: 'Your brain wants to learn 🧠', body: "You were on a roll. $daysAway days is too long to be away."),
        (title: 'We saved your spot 📚', body: 'Your flashcards are right where you left them. Ready?'),
      ];
    } else {
      pairs = [
        (title: 'Still here for you 💙', body: "Life gets busy — we get it. Your materials are ready when you are."),
        (title: 'Your future self needs you 🎓', body: "Come back. Even 5 minutes a day changes everything."),
        (title: 'One session. That\'s all. 🚀', body: "You don't have to catch up. Just start where you left off."),
      ];
    }

    final picked = pairs[_rng.nextInt(pairs.length)];
    return (title: picked.title, body: picked.body);
  }

  // ── Quiz / session completed ───────────────────────────────────────────────
  static ({String title, String body}) quizComplete(
    double pct, {
    String? materialTitle,
  }) {
    final subject = materialTitle ?? 'the quiz';

    if (pct >= 0.9) {
      final pairs = [
        (title: 'Outstanding! 🏆', body: "You aced $subject. That's mastery level!"),
        (title: 'Perfect game! 🎉', body: "$subject can't stop you. Keep crushing it!"),
        (title: 'You absolutely nailed it! ✨', body: "Top marks on $subject — incredibly proud of you!"),
      ];
      return pairs[_rng.nextInt(pairs.length)];
    } else if (pct >= 0.8) {
      final pairs = [
        (title: 'Great work! 🎉', body: "Strong performance on $subject. You're getting it!"),
        (title: 'Solid result! 👏', body: "You really know your stuff in $subject."),
        (title: 'Almost perfect! 🌟', body: "One more session on $subject and you'll own it."),
      ];
      return pairs[_rng.nextInt(pairs.length)];
    } else if (pct >= 0.6) {
      final pairs = [
        (title: 'Not bad! Keep going 💪', body: "Every session on $subject makes you stronger."),
        (title: 'Progress is progress! 📈', body: "You're building real momentum on $subject."),
        (title: "Good effort! 🙌", body: "Review $subject one more time and watch the score jump."),
      ];
      return pairs[_rng.nextInt(pairs.length)];
    } else {
      final pairs = [
        (title: 'Keep at it! 📚', body: "The more you review $subject, the easier it gets."),
        (title: "Don't give up! 💙", body: "Repetition is how it sticks — try $subject again."),
        (title: 'Every expert started here 🚀', body: "Review $subject again and you'll surprise yourself."),
      ];
      return pairs[_rng.nextInt(pairs.length)];
    }
  }

  // ── Freeze available reminder ──────────────────────────────────────────────
  static ({String title, String body}) freezeReminder() {
    final pairs = [
      (title: 'Protect your streak 🛡️', body: "You have a streak freeze available. Use it before midnight!"),
      (title: "Can't study tonight? 😬", body: 'Activate your streak freeze to keep your streak safe.'),
      (title: 'Freeze it! 🧊', body: "Your streak freeze is ready to use — don't let your streak die tonight."),
    ];

    final picked = pairs[_rng.nextInt(pairs.length)];
    return (title: picked.title, body: picked.body);
  }
}
