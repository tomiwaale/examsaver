"use client";

import { useEffect, useRef, useState, useCallback } from "react";

// ── Types ─────────────────────────────────────────────────────────────────────

type Room = {
  id: string;
  code: string;
  status: "lobby" | "active" | "completed" | "expired";
  topic: string | null;
  material_title: string | null;
  question_count: number;
  time_per_question: number;
  started_at: string | null;
};

type Player = {
  id: string;
  display_name: string;
  avatar_url: string | null;
  score: number;
  rank: number | null;
  finished: boolean;
};

type Question = {
  index: number;
  question: string;
  options: string[];
  correct_index: number;
  explanation: string | null;
};

type GuestSession = {
  playerId: string;
  guestToken: string;
};

// ── Constants ─────────────────────────────────────────────────────────────────

const API_BASE =
  process.env.NEXT_PUBLIC_API_BASE_URL ||
  "https://giving-courtesy-production.up.railway.app";

function calcPoints(isCorrect: boolean, timeTakenMs: number, timeLimitSeconds: number): number {
  if (!isCorrect) return 0;
  const penalty = Math.round((timeTakenMs / 1000 / timeLimitSeconds) * 50);
  return Math.max(10, Math.min(100, 100 - penalty));
}

// ── Main page ─────────────────────────────────────────────────────────────────

export default function GuestRoomPage({
  params,
}: {
  params: { token: string };
}) {
  const { token } = params;

  const [room, setRoom] = useState<Room | null>(null);
  const [players, setPlayers] = useState<Player[]>([]);
  const [questions, setQuestions] = useState<Question[]>([]);
  const [session, setSession] = useState<GuestSession | null>(null);
  const [answers, setAnswers] = useState<Record<number, { selected: number; correct: boolean; points: number }>>({});
  const [error, setError] = useState<string | null>(null);
  const [tick, setTick] = useState(0);

  const pollRef = useRef<NodeJS.Timeout | null>(null);
  const finishingRef = useRef(false);

  // ── Fetch room state ───────────────────────────────────────────────────────

  const fetchRoom = useCallback(async () => {
    try {
      const res = await fetch(`${API_BASE}/api/v1/rooms/guest/${token}`);
      if (!res.ok) {
        const body = await res.json().catch(() => ({}));
        setError(body.detail ?? "Room not found.");
        return;
      }
      const data = await res.json();
      setRoom(data.room);
      setPlayers(data.players ?? []);
      if (data.questions?.length > 0) setQuestions(data.questions);
    } catch {
      setError("Could not connect. Check your internet connection.");
    }
  }, [token]);

  // ── Polling ────────────────────────────────────────────────────────────────

  useEffect(() => {
    fetchRoom();
    pollRef.current = setInterval(fetchRoom, 3000);
    return () => {
      if (pollRef.current) clearInterval(pollRef.current);
    };
  }, [fetchRoom]);

  // ── Timer tick ─────────────────────────────────────────────────────────────

  useEffect(() => {
    const t = setInterval(() => setTick((n) => n + 1), 1000);
    return () => clearInterval(t);
  }, []);

  // ── Auto-navigate to results when time is up ───────────────────────────────

  useEffect(() => {
    if (!room?.started_at || room.status !== "active" || finishingRef.current) return;
    const endAt = new Date(room.started_at).getTime() + room.question_count * room.time_per_question * 1000;
    if (Date.now() >= endAt) {
      finishingRef.current = true;
      setRoom((r) => r ? { ...r, status: "completed" } : r);
    }
  }, [tick, room]);

  // ── Join room ──────────────────────────────────────────────────────────────

  async function joinRoom(guestName: string) {
    const res = await fetch(`${API_BASE}/api/v1/rooms/guest/${token}/join`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ guest_name: guestName }),
    });
    if (!res.ok) {
      const body = await res.json().catch(() => ({}));
      throw new Error(body.detail ?? "Could not join the room.");
    }
    const data = await res.json();
    setSession({ playerId: data.player_id, guestToken: data.guest_token });
    await fetchRoom();
  }

  // ── Submit answer ──────────────────────────────────────────────────────────

  async function submitAnswer(questionIndex: number, selectedIndex: number, timeTakenMs: number) {
    if (!session || answers[questionIndex] !== undefined) return;
    const q = questions[questionIndex];
    const isCorrect = selectedIndex === q.correct_index;
    const points = calcPoints(isCorrect, timeTakenMs, room!.time_per_question);

    // Optimistic update
    setAnswers((prev) => ({ ...prev, [questionIndex]: { selected: selectedIndex, correct: isCorrect, points } }));

    await fetch(`${API_BASE}/api/v1/rooms/guest/answer`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        guest_player_token: session.guestToken,
        question_index: questionIndex,
        selected_index: selectedIndex,
        time_taken_ms: timeTakenMs,
        time_limit_seconds: room!.time_per_question,
      }),
    }).catch(() => null);
  }

  // ── Render states ──────────────────────────────────────────────────────────

  if (error) return <ErrorScreen message={error} />;
  if (!room) return <LoadingScreen />;

  if (!session && room.status === "lobby") {
    return <NameEntryScreen roomCode={room.code} topic={room.topic ?? room.material_title ?? "Quiz"} onJoin={joinRoom} />;
  }

  if (room.status === "lobby") {
    return <LobbyScreen room={room} players={players} />;
  }

  if (room.status === "active" && questions.length > 0) {
    return (
      <LiveScreen
        room={room}
        players={players}
        questions={questions}
        answers={answers}
        tick={tick}
        onAnswer={submitAnswer}
      />
    );
  }

  if (room.status === "completed" || (room.status === "active" && finishingRef.current)) {
    return <ResultsScreen players={players} answers={answers} questions={questions} />;
  }

  if (room.status === "expired") {
    return <ErrorScreen message="This room has expired." />;
  }

  return <LoadingScreen />;
}

// ── Screens ───────────────────────────────────────────────────────────────────

function LoadingScreen() {
  return (
    <div className="min-h-screen flex items-center justify-center bg-surface">
      <div className="text-center">
        <div className="w-10 h-10 border-4 border-primary border-t-transparent rounded-full animate-spin mx-auto mb-4" />
        <p className="text-gray-500">Loading room…</p>
      </div>
    </div>
  );
}

function ErrorScreen({ message }: { message: string }) {
  return (
    <div className="min-h-screen flex items-center justify-center bg-surface p-6">
      <div className="text-center max-w-sm">
        <div className="text-5xl mb-4">😕</div>
        <h1 className="text-xl font-bold text-gray-800 mb-2">Something went wrong</h1>
        <p className="text-gray-500">{message}</p>
      </div>
    </div>
  );
}

function NameEntryScreen({
  roomCode,
  topic,
  onJoin,
}: {
  roomCode: string;
  topic: string;
  onJoin: (name: string) => Promise<void>;
}) {
  const [name, setName] = useState("");
  const [loading, setLoading] = useState(false);
  const [err, setErr] = useState("");

  async function handleJoin() {
    if (!name.trim()) { setErr("Enter your name to continue."); return; }
    setLoading(true);
    setErr("");
    try {
      await onJoin(name.trim());
    } catch (e: unknown) {
      setErr(e instanceof Error ? e.message : "Could not join.");
    } finally {
      setLoading(false);
    }
  }

  return (
    <div className="min-h-screen flex items-center justify-center bg-surface p-6">
      <div className="w-full max-w-sm bg-white rounded-2xl shadow-lg p-8">
        {/* Branding */}
        <div className="text-center mb-6">
          <div className="w-14 h-14 bg-primary rounded-2xl flex items-center justify-center mx-auto mb-3">
            <span className="text-white text-2xl font-extrabold">Q</span>
          </div>
          <h1 className="text-2xl font-extrabold text-gray-900">ExamSaver</h1>
          <p className="text-gray-500 text-sm mt-1">You&apos;ve been invited to a quiz!</p>
        </div>

        {/* Room info */}
        <div className="bg-primary/8 rounded-xl p-4 mb-6 text-center">
          <p className="text-xs text-gray-500 uppercase tracking-wider mb-1">Room</p>
          <p className="text-2xl font-black text-primary tracking-widest">{roomCode}</p>
          <p className="text-sm text-gray-600 mt-1">{topic}</p>
        </div>

        {/* Name input */}
        <label className="block text-sm font-semibold text-gray-700 mb-1">Your name</label>
        <input
          type="text"
          value={name}
          onChange={(e) => setName(e.target.value)}
          onKeyDown={(e) => e.key === "Enter" && handleJoin()}
          placeholder="e.g. Alex"
          maxLength={30}
          className="w-full border border-gray-300 rounded-xl px-4 py-3 text-base focus:outline-none focus:ring-2 focus:ring-primary/50 mb-1"
        />
        {err && <p className="text-red-500 text-sm mb-3">{err}</p>}

        <button
          onClick={handleJoin}
          disabled={loading}
          className="w-full bg-primary text-white font-bold py-3 rounded-xl mt-4 hover:bg-primary/90 transition disabled:opacity-50"
        >
          {loading ? "Joining…" : "Join Game"}
        </button>

        <p className="text-center text-xs text-gray-400 mt-4">
          No account needed · Powered by ExamSaver
        </p>
      </div>
    </div>
  );
}

function LobbyScreen({ room, players }: { room: Room; players: Player[] }) {
  return (
    <div className="min-h-screen bg-primary flex flex-col">
      {/* Room code */}
      <div className="flex-1 flex flex-col items-center justify-center p-6 text-white">
        <p className="text-sm font-semibold opacity-70 uppercase tracking-wider mb-2">Room code</p>
        <p className="text-5xl font-black tracking-widest mb-2">{room.code}</p>
        <p className="text-sm opacity-70">{room.question_count} questions · {room.time_per_question}s each</p>
      </div>

      {/* Player list */}
      <div className="bg-white rounded-t-3xl p-6">
        <p className="font-bold text-gray-800 mb-4">{players.length} player{players.length !== 1 ? "s" : ""} in the lobby</p>
        <div className="space-y-2">
          {players.map((p) => (
            <div key={p.id} className="flex items-center gap-3 bg-gray-50 rounded-xl px-4 py-3">
              <div className="w-8 h-8 rounded-full bg-primary/10 flex items-center justify-center font-bold text-primary text-sm">
                {p.display_name[0]?.toUpperCase()}
              </div>
              <span className="font-medium text-gray-800">{p.display_name}</span>
            </div>
          ))}
        </div>
        <div className="mt-6 flex items-center gap-2 text-gray-400 text-sm justify-center">
          <div className="w-4 h-4 border-2 border-gray-300 border-t-primary rounded-full animate-spin" />
          Waiting for host to start…
        </div>
      </div>
    </div>
  );
}

function LiveScreen({
  room,
  players,
  questions,
  answers,
  tick,
  onAnswer,
}: {
  room: Room;
  players: Player[];
  questions: Question[];
  answers: Record<number, { selected: number; correct: boolean; points: number }>;
  tick: number;
  onAnswer: (idx: number, sel: number, ms: number) => void;
}) {
  void tick; // used by parent to force re-renders

  const startedAt = room.started_at ? new Date(room.started_at).getTime() : Date.now();
  const elapsed = Math.floor((Date.now() - startedAt) / 1000);
  const currentIndex = Math.min(Math.floor(elapsed / room.time_per_question), room.question_count - 1);
  const secondsIntoQuestion = elapsed % room.time_per_question;
  const secondsLeft = room.time_per_question - secondsIntoQuestion;
  const progress = secondsLeft / room.time_per_question;

  const question = questions[currentIndex];
  const myAnswer = answers[currentIndex];
  const questionStartMs = startedAt + currentIndex * room.time_per_question * 1000;

  const sortedPlayers = [...players].sort((a, b) => b.score - a.score).slice(0, 3);

  if (!question) return <LoadingScreen />;

  function handleSelect(optionIndex: number) {
    if (myAnswer !== undefined) return;
    const timeTakenMs = Date.now() - questionStartMs;
    onAnswer(currentIndex, optionIndex, timeTakenMs);
  }

  const timerColor = progress > 0.5 ? "text-green-500" : progress > 0.25 ? "text-yellow-500" : "text-red-500";
  const timerBg = progress > 0.5 ? "bg-green-50 border-green-200" : progress > 0.25 ? "bg-yellow-50 border-yellow-200" : "bg-red-50 border-red-200";

  return (
    <div className="min-h-screen bg-surface flex flex-col">
      {/* Header */}
      <div className="flex items-center justify-between px-5 pt-5 pb-2">
        <span className="text-sm font-semibold text-gray-500">
          Q{currentIndex + 1}/{room.question_count}
        </span>
        <span className={`text-sm font-bold px-3 py-1 rounded-full border ${timerColor} ${timerBg}`}>
          ⏱ {secondsLeft}s
        </span>
      </div>

      {/* Progress bar */}
      <div className="mx-5 h-1.5 bg-gray-200 rounded-full overflow-hidden">
        <div
          className="h-full bg-primary rounded-full transition-all duration-1000"
          style={{ width: `${((currentIndex + 1) / room.question_count) * 100}%` }}
        />
      </div>

      {/* Question */}
      <div className="mx-5 mt-4 bg-primary rounded-2xl p-5">
        <p className="text-white font-semibold text-base leading-snug">{question.question}</p>
      </div>

      {/* Options */}
      <div className="mx-5 mt-4 space-y-3 flex-1">
        {question.options.map((opt, i) => {
          let cls = "border-gray-200 bg-white text-gray-800";
          let icon: string | null = null;
          if (myAnswer !== undefined) {
            if (i === myAnswer.selected && myAnswer.correct) {
              cls = "border-green-400 bg-green-50 text-green-800";
              icon = "✓";
            } else if (i === myAnswer.selected && !myAnswer.correct) {
              cls = "border-red-400 bg-red-50 text-red-800";
              icon = "✗";
            } else if (i === question.correct_index && !myAnswer.correct) {
              cls = "border-green-300 bg-green-50/50 text-green-700";
            } else {
              cls = "border-gray-100 bg-gray-50 text-gray-400";
            }
          }
          return (
            <button
              key={i}
              onClick={() => handleSelect(i)}
              disabled={myAnswer !== undefined}
              className={`w-full text-left border-2 rounded-xl px-4 py-3 font-medium transition-all flex items-center justify-between ${cls}`}
            >
              <span>{opt}</span>
              {icon && <span className="font-bold text-lg">{icon}</span>}
            </button>
          );
        })}
      </div>

      {/* Mini leaderboard */}
      {sortedPlayers.length > 0 && (
        <div className="mx-5 mt-4 mb-5 bg-white rounded-xl px-4 py-3 flex justify-around shadow-sm">
          {sortedPlayers.map((p, i) => (
            <div key={p.id} className="text-center">
              <div className="text-lg">{["🥇", "🥈", "🥉"][i]}</div>
              <div className="text-xs font-medium text-gray-700 max-w-[60px] truncate">{p.display_name}</div>
              <div className="text-xs font-bold text-primary">{p.score} pts</div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

function ResultsScreen({
  players,
  answers,
  questions,
}: {
  players: Player[];
  answers: Record<number, { selected: number; correct: boolean; points: number }>;
  questions: Question[];
}) {
  const sorted = [...players].sort((a, b) => b.score - a.score);
  const myScore = Object.values(answers).reduce((s, a) => s + a.points, 0);
  const correct = Object.values(answers).filter((a) => a.correct).length;
  const medals = ["🥇", "🥈", "🥉"];

  return (
    <div className="min-h-screen bg-surface flex flex-col">
      {/* My result hero */}
      <div className="bg-gradient-to-br from-primary to-primary-400 text-white px-6 py-10 text-center">
        <div className="text-5xl mb-2">
          {sorted[0]?.score === myScore && correct > 0 ? "🥇" : "🎯"}
        </div>
        <h1 className="text-2xl font-black">Quiz Complete!</h1>
        <div className="flex justify-center gap-8 mt-6">
          <div>
            <p className="text-3xl font-black">{myScore}</p>
            <p className="text-sm opacity-70">My score</p>
          </div>
          <div>
            <p className="text-3xl font-black">{correct}/{questions.length}</p>
            <p className="text-sm opacity-70">Correct</p>
          </div>
          <div>
            <p className="text-3xl font-black">
              {questions.length > 0 ? Math.round((correct / questions.length) * 100) : 0}%
            </p>
            <p className="text-sm opacity-70">Accuracy</p>
          </div>
        </div>
      </div>

      {/* Leaderboard */}
      <div className="flex-1 px-5 py-6">
        <h2 className="font-bold text-gray-800 mb-3">Leaderboard</h2>
        <div className="space-y-2">
          {sorted.map((p, i) => (
            <div
              key={p.id}
              className="flex items-center gap-3 bg-white rounded-xl px-4 py-3 shadow-sm"
            >
              <span className="text-xl w-8 text-center">{medals[i] ?? `#${i + 1}`}</span>
              <div className="w-8 h-8 rounded-full bg-primary/10 flex items-center justify-center font-bold text-primary text-sm flex-shrink-0">
                {p.display_name[0]?.toUpperCase()}
              </div>
              <span className="flex-1 font-medium text-gray-800 truncate">{p.display_name}</span>
              <span className="font-bold text-primary">{p.score} pts</span>
            </div>
          ))}
        </div>
      </div>

      {/* CTA */}
      <div className="px-5 pb-8 text-center">
        <p className="text-sm text-gray-500 mb-3">Want to create your own quizzes?</p>
        <a
          href="https://examsaver.app"
          className="inline-block bg-primary text-white font-bold px-8 py-3 rounded-xl hover:bg-primary/90 transition"
        >
          Download ExamSaver Free
        </a>
      </div>
    </div>
  );
}
