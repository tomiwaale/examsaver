"use client";

import { useEffect, useRef, useState } from "react";
import Link from "next/link";
import {
  Rocket, Play, Star, Check, Sparkles, TrendingUp, FileText,
  Layers, CircleCheckBig, AlignLeft, MousePointerClick, RotateCcw,
  ChevronLeft, ChevronRight, Zap, Swords, Trophy, Mic,
  HeartPulse, Scale, Languages, Cpu, X, RefreshCw, Plus, Apple,
} from "lucide-react";

const APP_URL = "https://examsaver.netlify.app/";
const PLAY_STORE_URL = "https://play.google.com/store";
const APP_STORE_URL = "https://apps.apple.com";

const FLASHCARDS = [
  { q: "What process do plants use to convert light into chemical energy?", a: "Photosynthesis — converting CO₂ and water into glucose and oxygen using sunlight." },
  { q: "What is the powerhouse of the cell?", a: "The mitochondria — it produces ATP, the cell's main energy currency." },
  { q: "Which molecule carries genetic information in cells?", a: "DNA (deoxyribonucleic acid), stored in the nucleus." },
  { q: "What is the basic structural unit of all living organisms?", a: "The cell — every living thing is made of one or more cells." },
];

const MCQ_QUESTIONS = [
  {
    q: "Which organelle is responsible for protein synthesis in a cell?",
    opts: [{ t: "Golgi apparatus", c: false }, { t: "Ribosome", c: true }, { t: "Lysosome", c: false }, { t: "Vacuole", c: false }],
    why: "Ribosomes read mRNA and assemble amino acids into proteins.",
  },
  {
    q: "What is the pH of a neutral solution at 25°C?",
    opts: [{ t: "0", c: false }, { t: "7", c: true }, { t: "10", c: false }, { t: "14", c: false }],
    why: "At 25°C, pure water has equal H⁺ and OH⁻ concentrations, giving a pH of 7.",
  },
  {
    q: "Which gas do plants release during photosynthesis?",
    opts: [{ t: "Carbon dioxide", c: false }, { t: "Nitrogen", c: false }, { t: "Oxygen", c: true }, { t: "Methane", c: false }],
    why: "Water is split during the light reactions, releasing oxygen as a by-product.",
  },
];

const FAQ_ITEMS = [
  { q: "What kinds of files can I upload?", a: "PDFs, images and photos of pages, plain or pasted text, and audio/voice recordings. ExamSaver reads them all and turns the content into study material." },
  { q: "Is ExamSaver free to use?", a: "Yes — you can download and start generating study sets for free on both Android and iOS, or jump straight into the web app. Generous limits keep everyday revision free." },
  { q: "Can I use it on the web and on my phone?", a: "Absolutely. Use the web app in your browser on a laptop, and the Google Play or App Store apps on the go. Your study sets stay in sync across devices." },
  { q: "How accurate is the AI-generated content?", a: "The AI is tuned for study material and works directly from what you upload, so cards and summaries stay grounded in your own notes. You can always edit any card before reviewing." },
  { q: "Can I study and compete with friends?", a: "Yes. Share a room code for real-time quiz battles, or run structured competitions with leaderboards for a whole class or club." },
];

const KEYS = ["A", "B", "C", "D"];

function AppIcon({ className, style }: { className?: string; style?: React.CSSProperties }) {
  return (
    <svg className={className} style={style} xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" aria-hidden="true">
      <rect x="0" y="0" width="100" height="100" rx="24" fill="#1fd6b0" />
      <rect x="26" y="46" width="34" height="8" rx="4" fill="#1c1857" />
      <rect x="26" y="59" width="44" height="8" rx="4" fill="#1c1857" />
      <rect x="26" y="72" width="28" height="8" rx="4" fill="#1c1857" />
      <path d="M63 14 H87 L63 38 Z" fill="#0f9f82" />
    </svg>
  );
}

type DemoTab = "flashcards" | "mcq" | "summary";
type CaseTab = "med" | "law" | "lang" | "eng";

export default function LandingPageContent() {
  const [scrolled, setScrolled] = useState(false);
  const [demoTab, setDemoTab] = useState<DemoTab>("flashcards");
  const [fcIndex, setFcIndex] = useState(0);
  const [fcFlipped, setFcFlipped] = useState(false);
  const [mcqIndex, setMcqIndex] = useState(0);
  const [mcqAnswered, setMcqAnswered] = useState(false);
  const [mcqSelected, setMcqSelected] = useState<number | null>(null);
  const [summaryKey, setSummaryKey] = useState(0);
  const [summaryIn, setSummaryIn] = useState(false);
  const [activeCase, setActiveCase] = useState<CaseTab>("med");
  const [openFaq, setOpenFaq] = useState<number | null>(null);
  const faqARef = useRef<(HTMLDivElement | null)[]>([]);

  // Nav scroll
  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 24);
    window.addEventListener("scroll", onScroll, { passive: true });
    onScroll();
    return () => window.removeEventListener("scroll", onScroll);
  }, []);

  // Scroll reveal
  useEffect(() => {
    const reveals = document.querySelectorAll(".lp .reveal");
    let fired = false;
    const revealAll = () => reveals.forEach((el) => el.classList.add("in"));
    if ("IntersectionObserver" in window) {
      const io = new IntersectionObserver(
        (entries) => {
          fired = true;
          entries.forEach((e) => { if (e.isIntersecting) { e.target.classList.add("in"); io.unobserve(e.target); } });
        },
        { threshold: 0.12, rootMargin: "0px 0px -8% 0px" }
      );
      reveals.forEach((el) => io.observe(el));
      setTimeout(() => { if (!fired) revealAll(); }, 700);
      return () => io.disconnect();
    } else {
      revealAll();
    }
  }, []);

  // Count-up stats
  useEffect(() => {
    const counts = document.querySelectorAll(".lp [data-count]");
    const animate = (el: Element) => {
      const target = parseFloat(el.getAttribute("data-count") || "0");
      const dec = parseInt(el.getAttribute("data-decimals") || "0", 10);
      const dur = 1500;
      let start: number | null = null;
      const frame = (ts: number) => {
        if (!start) start = ts;
        const p = Math.min((ts - start) / dur, 1);
        const val = target * (1 - Math.pow(1 - p, 3));
        el.textContent = dec ? val.toFixed(dec) : Math.round(val).toString();
        if (p < 1) requestAnimationFrame(frame);
        else el.textContent = dec ? target.toFixed(dec) : Math.round(target).toString();
      };
      requestAnimationFrame(frame);
    };
    let fired = false;
    if ("IntersectionObserver" in window) {
      const cio = new IntersectionObserver(
        (entries) => {
          fired = true;
          entries.forEach((e) => { if (e.isIntersecting) { animate(e.target); cio.unobserve(e.target); } });
        },
        { threshold: 0.5 }
      );
      counts.forEach((el) => cio.observe(el));
      setTimeout(() => {
        if (!fired) counts.forEach((el) => {
          const target = parseFloat(el.getAttribute("data-count") || "0");
          const dec = parseInt(el.getAttribute("data-decimals") || "0", 10);
          el.textContent = dec ? target.toFixed(dec) : Math.round(target).toString();
        });
      }, 900);
      return () => cio.disconnect();
    } else {
      counts.forEach(animate);
    }
  }, []);

  // Summary stagger when tab switches to summary
  useEffect(() => {
    if (demoTab === "summary") {
      setSummaryIn(false);
      setSummaryKey((k) => k + 1);
      const t = setTimeout(() => setSummaryIn(true), 60);
      return () => clearTimeout(t);
    }
  }, [demoTab]);

  const goToCard = (idx: number) => {
    setFcFlipped(false);
    setTimeout(() => setFcIndex(idx), 180);
  };

  const answerMCQ = (idx: number) => {
    if (mcqAnswered) return;
    setMcqSelected(idx);
    setMcqAnswered(true);
  };

  const nextMCQ = () => {
    setMcqIndex((i) => (i + 1) % MCQ_QUESTIONS.length);
    setMcqAnswered(false);
    setMcqSelected(null);
  };

  const scrollTo = (e: React.MouseEvent, id: string) => {
    e.preventDefault();
    if (id === "#top") { window.scrollTo({ top: 0, behavior: "smooth" }); return; }
    const el = document.querySelector(id);
    if (el) window.scrollTo({ top: el.getBoundingClientRect().top + window.scrollY - 70, behavior: "smooth" });
  };

  const currentCard = FLASHCARDS[fcIndex];
  const currentMCQ = MCQ_QUESTIONS[mcqIndex];

  return (
    <div className="lp">
      {/* NAV */}
      <header className={`nav${scrolled ? " scrolled" : ""}`} id="nav">
        <div className="wrap nav-inner">
          <a href="#top" className="brand" onClick={(e) => scrollTo(e, "#top")}>
            <AppIcon className="logo" /><span><span className="brand-exam">Exam</span><span className="brand-saver">Saver</span></span>
          </a>
          <nav className="nav-links">
            {(["#features", "#demo", "#how", "#cases", "#faq"] as const).map((href) => (
              <a key={href} href={href} className="nav-link" onClick={(e) => scrollTo(e, href)}>
                {{ "#features": "Features", "#demo": "See it work", "#how": "How it works", "#cases": "Use cases", "#faq": "FAQ" }[href]}
              </a>
            ))}
          </nav>
          <div className="nav-cta">
            <a href={APP_URL} target="_blank" rel="noopener noreferrer" className="btn btn-mint">Open web app</a>
          </div>
        </div>
      </header>

      {/* HERO */}
      <section className="hero" id="top">
        <div className="hero-bg"><span className="glow g1" /><span className="glow g2" /><span className="grid" /></div>
        <div className="wrap hero-inner">
          <div className="hero-copy">
            <span className="lp-badge reveal"><span className="dot" /> AI-powered study companion</span>
            <h1 className="reveal" data-delay="1">
              Turn any document into <span className="accent">smart study tools</span>
            </h1>
            <p className="hero-sub reveal" data-delay="2">
              Drop in your lecture notes, PDFs, textbook pages, or voice recordings — ExamSaver instantly builds{" "}
              <strong>flashcards, MCQ quizzes, and concise summaries</strong> so you revise smarter, not longer.
            </p>
            <div className="hero-actions reveal" data-delay="3">
              <a href={APP_URL} target="_blank" rel="noopener noreferrer" className="btn btn-mint">
                <Rocket /> Open the web app
              </a>
              <a href="#demo" className="btn btn-outline" onClick={(e) => scrollTo(e, "#demo")}>
                <Play /> See what it does
              </a>
            </div>
            <div className="store-row reveal" data-delay="4">
              <a href={PLAY_STORE_URL} target="_blank" rel="noopener noreferrer" className="store-badge">
                <Play /><span><span className="sb-small">Get it on</span><span className="sb-big">Google Play</span></span>
              </a>
              <a href={APP_STORE_URL} target="_blank" rel="noopener noreferrer" className="store-badge">
                <Apple /><span><span className="sb-small">Download on the</span><span className="sb-big">App Store</span></span>
              </a>
            </div>
            <div className="hero-meta reveal" data-delay="5">
              <span className="avatars"><span /><span /><span /><span /></span>
              <span className="stars"><Star /><Star /><Star /><Star /><Star /></span>
              <span>Loved by students worldwide</span>
            </div>
          </div>
          <div className="hero-visual reveal" data-delay="3">
            <span className="orbit" /><span className="orbit o2" />
            <div className="phone">
              <span className="phone-notch" />
              <div className="phone-screen">
                <div className="ps-top">
                  <div className="ps-title">Biology 201 — Notes</div>
                  <div className="ps-meta">12 flashcards · 8 MCQs · 1 summary</div>
                </div>
                <div className="ps-body">
                  <div className="mini-card">
                    <div className="mini-card-inner">
                      <div className="mini-face mini-front">
                        <span className="q-tag">Flashcard</span>
                        <span className="q-text">What is the powerhouse of the cell?</span>
                      </div>
                      <div className="mini-face mini-back">
                        <span className="q-tag">Answer</span>
                        <span className="q-text">The mitochondria — it generates ATP through respiration.</span>
                      </div>
                    </div>
                  </div>
                  <div className="mini-pills">
                    <span className="mini-pill fill" /><span className="mini-pill fill" />
                    <span className="mini-pill fill" /><span className="mini-pill" /><span className="mini-pill" />
                  </div>
                  <div className="mini-mcq">
                    <div className="mini-row"><span className="mini-line w70" /></div>
                    <div className="mini-opt">A · Nucleus</div>
                    <div className="mini-opt correct"><Check className="tick" /> B · Mitochondria</div>
                  </div>
                </div>
              </div>
            </div>
            <div className="float-chip fc1">
              <span className="fc-ico" style={{ background: "rgba(31,214,176,.16)", color: "var(--mint-deep)" }}><Sparkles /></span>
              <span>Generated<br /><span className="fc-sub">in 4 seconds</span></span>
            </div>
            <div className="float-chip fc2">
              <span className="fc-ico" style={{ background: "rgba(61,55,176,.12)", color: "var(--indigo-600)" }}><TrendingUp /></span>
              <span>Recall +38%<br /><span className="fc-sub">this week</span></span>
            </div>
            <div className="float-chip fc3">
              <span className="fc-ico" style={{ background: "rgba(31,214,176,.16)", color: "var(--mint-deep)" }}><FileText /></span>
              <span>PDF imported</span>
            </div>
          </div>
        </div>
        <div className="hero-divider" aria-hidden="true">
          <svg viewBox="0 0 1440 90" preserveAspectRatio="none"><path d="M0,90 L0,40 Q720,-10 1440,40 L1440,90 Z" fill="#f6f5ef" /></svg>
        </div>
      </section>

      {/* STATS */}
      <section className="stats">
        <div className="wrap stats-grid">
          {[
            { count: "40", suffix: "k+", label: "Active students" },
            { count: "1.2", decimals: "1", suffix: "M", label: "Study sets generated", delay: "1" },
            { count: "9", suffix: "M+", label: "Flashcards reviewed", delay: "2" },
            { count: "4.8", decimals: "1", suffix: "★", label: "Average store rating", delay: "3" },
          ].map((s, i) => (
            <div key={i} className="stat reveal" data-delay={s.delay}>
              <div className="num">
                <span data-count={s.count} {...(s.decimals ? { "data-decimals": s.decimals } : {})}>0</span>
                <span className="suffix">{s.suffix}</span>
              </div>
              <div className="label">{s.label}</div>
            </div>
          ))}
        </div>
      </section>

      {/* DEMO */}
      <section className="demo section" id="demo">
        <div className="wrap">
          <div className="demo-head reveal">
            <span className="eyebrow">See it in action</span>
            <h2>Try the study tools right here</h2>
            <p>This is exactly what ExamSaver builds from a single set of notes. Flip a card, answer a question, read the summary.</p>
          </div>
          <div className="demo-stage reveal" data-delay="1">
            <div className="demo-tabs" role="tablist">
              {([
                { key: "flashcards" as DemoTab, icon: <Layers />, title: "Flashcards", desc: "Tap to flip. Spaced repetition surfaces the right card at the right time." },
                { key: "mcq" as DemoTab, icon: <CircleCheckBig />, title: "MCQ quiz", desc: "Auto-generated questions with instant feedback and explanations." },
                { key: "summary" as DemoTab, icon: <AlignLeft />, title: "Smart summary", desc: "The whole chapter distilled into the points that actually matter." },
              ]).map((tab) => (
                <button key={tab.key} className={`demo-tab${demoTab === tab.key ? " active" : ""}`} onClick={() => setDemoTab(tab.key)}>
                  <span className="dt-ico">{tab.icon}</span>
                  <span><h4>{tab.title}</h4><p>{tab.desc}</p></span>
                </button>
              ))}
            </div>
            <div className="demo-panel-wrap">
              {/* Flashcards panel */}
              <div className={`demo-panel${demoTab === "flashcards" ? " active" : ""}`}>
                <div className="fc-demo">
                  <div className={`flashcard${fcFlipped ? " flipped" : ""}`} onClick={() => setFcFlipped((f) => !f)}>
                    <div className="flashcard-inner">
                      <div className="fc-face fc-front">
                        <span className="fc-tag">Question</span>
                        <div className="fc-q">{currentCard.q}</div>
                        <span className="fc-hint"><MousePointerClick /> Click the card to reveal the answer</span>
                      </div>
                      <div className="fc-face fc-back">
                        <span className="fc-tag">Answer</span>
                        <div className="fc-q">{currentCard.a}</div>
                        <span className="fc-hint"><RotateCcw /> Click again to flip back</span>
                      </div>
                    </div>
                  </div>
                  <div className="fc-controls">
                    <button className="fc-nav" aria-label="Previous card"
                      onClick={(e) => { e.stopPropagation(); goToCard((fcIndex - 1 + FLASHCARDS.length) % FLASHCARDS.length); }}>
                      <ChevronLeft />
                    </button>
                    <span className="fc-count">{fcIndex + 1} / {FLASHCARDS.length}</span>
                    <button className="fc-nav" aria-label="Next card"
                      onClick={(e) => { e.stopPropagation(); goToCard((fcIndex + 1) % FLASHCARDS.length); }}>
                      <ChevronRight />
                    </button>
                  </div>
                </div>
              </div>

              {/* MCQ panel */}
              <div className={`demo-panel${demoTab === "mcq" ? " active" : ""}`}>
                <div className="mcq-demo">
                  <div className="mcq-q">{currentMCQ.q}</div>
                  <div className="mcq-opts">
                    {currentMCQ.opts.map((opt, i) => {
                      let cls = "mcq-opt";
                      if (mcqAnswered) {
                        cls += " locked";
                        if (opt.c) cls += " correct";
                        else if (mcqSelected === i) cls += " wrong";
                        else cls += " dim";
                      }
                      return (
                        <button key={i} className={cls} onClick={() => answerMCQ(i)}>
                          <span className="key">{KEYS[i]}</span> {opt.t}
                          {opt.c ? <Check className="res" /> : <X className="res" />}
                        </button>
                      );
                    })}
                  </div>
                  <div className={`mcq-feedback${mcqAnswered ? " show" : ""}`}>
                    {mcqAnswered && (<><strong>{currentMCQ.opts[mcqSelected!]?.c ? "Correct!" : "Not quite."}</strong> {currentMCQ.why}</>)}
                  </div>
                  <button className={`mcq-reset${mcqAnswered ? " show" : ""}`} onClick={nextMCQ}>
                    <RefreshCw /> Try another question
                  </button>
                </div>
              </div>

              {/* Summary panel */}
              <div className={`demo-panel${demoTab === "summary" ? " active" : ""}`}>
                <div className="sum-demo">
                  <span className="sum-src"><FileText /> From: Cell Biology — Chapter 4.pdf</span>
                  <h4>Key takeaways</h4>
                  {[
                    { n: "1", text: <><b>Cells</b> are the basic structural and functional unit of all living organisms.</> },
                    { n: "2", text: <><b>Mitochondria</b> produce ATP — the cell's main energy currency.</> },
                    { n: "3", text: <><b>Ribosomes</b> assemble proteins from amino acids using mRNA instructions.</> },
                    { n: "4", text: <>The <b>nucleus</b> stores DNA and directs the cell's activities.</> },
                  ].map((pt, i) => (
                    <div key={`${summaryKey}-${i}`} className={`sum-point${summaryIn ? " in" : ""}`}
                      style={summaryIn ? { animationDelay: `${120 * i + 80}ms` } : {}}>
                      <span className="sp-dot">{pt.n}</span>
                      <p>{pt.text}</p>
                    </div>
                  ))}
                </div>
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* FEATURES */}
      <section className="features section" id="features">
        <div className="wrap">
          <div className="sec-head reveal">
            <span className="eyebrow">Everything in one app</span>
            <h2>Everything you need to ace your exams</h2>
            <p>From the moment you upload to the night before the exam — one app handles generating, practising, and competing.</p>
          </div>
          <div className="feat-grid">
            {[
              { icon: <Zap />, title: "Instant AI generation", desc: "Upload a PDF, snap a photo, or paste text and get flashcards, MCQs, and a clean summary generated in seconds.", tag: "PDF · Image · Text · Voice" },
              { icon: <Layers />, title: "Smart flashcards", desc: "Spaced-repetition scheduling resurfaces each card at exactly the right moment, so the hard ones stick.", tag: "Spaced repetition", delay: "1" },
              { icon: <CircleCheckBig />, title: "MCQ practice", desc: "Test yourself with auto-generated multiple-choice questions, track your scores, and spot weak areas fast.", tag: "Instant scoring", delay: "2" },
              { icon: <Swords />, title: "Live challenges", desc: "Challenge friends to real-time quiz battles. Share a code, join a room, and compete head-to-head.", tag: "Real-time multiplayer" },
              { icon: <Trophy />, title: "Competitions", desc: "Clubs and organisations can run structured competitions with live leaderboards and custom question sets.", tag: "Leaderboards", delay: "1" },
              { icon: <Mic />, title: "Voice notes", desc: "Record a lecture or a quick thought — ExamSaver transcribes it and turns it straight into study material.", tag: "Auto-transcribe", delay: "2" },
            ].map((f, i) => (
              <article key={i} className="feat-card reveal" data-delay={f.delay}>
                <div className="feat-ico">{f.icon}</div>
                <h3>{f.title}</h3>
                <p>{f.desc}</p>
                <span className="feat-tag">{f.tag}</span>
              </article>
            ))}
          </div>
        </div>
      </section>

      {/* HOW IT WORKS */}
      <section className="how section" id="how">
        <div className="hero-bg"><span className="glow g1" /><span className="glow g2" /><span className="grid" /></div>
        <div className="wrap">
          <div className="sec-head reveal">
            <span className="eyebrow">Three simple steps</span>
            <h2>From upload to exam-ready in minutes</h2>
            <p>No setup, no manual card-making. Just bring your material and start revising.</p>
          </div>
          <div className="steps">
            <div className="step reveal"><div className="step-num">1</div><h3>Upload your material</h3><p>PDFs, images, pasted text, or voice recordings — any format works.</p></div>
            <div className="step reveal" data-delay="1"><div className="step-num">2</div><h3>AI builds your set</h3><p>ExamSaver analyses the content and generates flashcards, MCQs, and a concise summary.</p></div>
            <div className="step reveal" data-delay="2"><div className="step-num">3</div><h3>Practise &amp; track progress</h3><p>Study at your own pace, challenge friends, and watch your knowledge grow over time.</p></div>
          </div>
        </div>
      </section>

      {/* USE CASES */}
      <section className="cases section" id="cases">
        <div className="wrap">
          <div className="sec-head reveal">
            <span className="eyebrow">Built for every subject</span>
            <h2>Whatever you&apos;re studying, ExamSaver fits</h2>
            <p>Dense reading, heavy memorisation, or pure vocabulary — the AI adapts to your material.</p>
          </div>
          <div className="case-tabs reveal" data-delay="1">
            {(["med", "law", "lang", "eng"] as CaseTab[]).map((key) => (
              <button key={key} className={`case-tab${activeCase === key ? " active" : ""}`} onClick={() => setActiveCase(key)}>
                {{ med: "Medical students", law: "Law students", lang: "Language learners", eng: "Engineering" }[key]}
              </button>
            ))}
          </div>
          <div className="case-panels reveal" data-delay="2">
            <div className={`case-panel${activeCase === "med" ? " active" : ""}`}>
              <div className="case-copy">
                <h3>Master anatomy without the burnout</h3>
                <p>Turn hundreds of pages of lecture slides into focused flashcard decks and quiz banks — then drill the terms that won&apos;t stick.</p>
                <ul className="case-list"><li><Check /> Convert dense PDFs and diagrams into clean recall cards</li><li><Check /> Spaced repetition tuned for high-volume memorisation</li><li><Check /> Self-test with MCQs that mirror exam phrasing</li></ul>
              </div>
              <div className="case-visual">
                <div className="case-doc">
                  <div className="cd-head"><span className="cd-ico"><HeartPulse /></span><span><span className="cd-title">The Cardiac Cycle</span><br /><span className="cd-sub">Physiology · 24 cards</span></span></div>
                  <div className="cd-line w95" /><div className="cd-line w80" /><div className="cd-line w60" />
                </div>
                <span className="cd-chip"><Sparkles style={{ width: 14, height: 14 }} /> 24 flashcards · 12 MCQs created</span>
              </div>
            </div>
            <div className={`case-panel${activeCase === "law" ? " active" : ""}`}>
              <div className="case-copy">
                <h3>Remember every case and statute</h3>
                <p>Drop in case briefs and statutes — ExamSaver pulls out holdings, principles, and key facts into reviewable cards.</p>
                <ul className="case-list"><li><Check /> Summarise long judgments into the ratio that matters</li><li><Check /> Build issue-spotting MCQs from your reading list</li><li><Check /> Quiz friends on case names before the exam</li></ul>
              </div>
              <div className="case-visual">
                <div className="case-doc">
                  <div className="cd-head"><span className="cd-ico"><Scale /></span><span><span className="cd-title">Contract Law — Offer &amp; Acceptance</span><br /><span className="cd-sub">Case briefs · 18 cards</span></span></div>
                  <div className="cd-line w80" /><div className="cd-line w95" /><div className="cd-line w60" />
                </div>
                <span className="cd-chip"><Sparkles style={{ width: 14, height: 14 }} /> Holdings extracted automatically</span>
              </div>
            </div>
            <div className={`case-panel${activeCase === "lang" ? " active" : ""}`}>
              <div className="case-copy">
                <h3>Build vocabulary that actually sticks</h3>
                <p>Paste a word list or record yourself speaking — get two-sided flashcards and quizzes tuned for fast recall.</p>
                <ul className="case-list"><li><Check /> Auto-create term/definition cards from any list</li><li><Check /> Voice notes transcribed into practice material</li><li><Check /> Daily review keeps new words from fading</li></ul>
              </div>
              <div className="case-visual">
                <div className="case-doc">
                  <div className="cd-head"><span className="cd-ico"><Languages /></span><span><span className="cd-title">Spanish — Unit 3 Vocabulary</span><br /><span className="cd-sub">Vocabulary · 60 cards</span></span></div>
                  <div className="cd-line w60" /><div className="cd-line w95" /><div className="cd-line w80" />
                </div>
                <span className="cd-chip"><Sparkles style={{ width: 14, height: 14 }} /> 60 word pairs ready to review</span>
              </div>
            </div>
            <div className={`case-panel${activeCase === "eng" ? " active" : ""}`}>
              <div className="case-copy">
                <h3>Lock in formulas and concepts</h3>
                <p>Feed it problem sheets and lecture notes — get concept cards, worked-definition summaries, and concept-check MCQs.</p>
                <ul className="case-list"><li><Check /> Turn formula sheets into quick-recall cards</li><li><Check /> Summaries that connect concepts, not just list them</li><li><Check /> Track which topics still trip you up</li></ul>
              </div>
              <div className="case-visual">
                <div className="case-doc">
                  <div className="cd-head"><span className="cd-ico"><Cpu /></span><span><span className="cd-title">Thermodynamics — Laws &amp; Cycles</span><br /><span className="cd-sub">Lecture notes · 32 cards</span></span></div>
                  <div className="cd-line w95" /><div className="cd-line w60" /><div className="cd-line w80" />
                </div>
                <span className="cd-chip"><Sparkles style={{ width: 14, height: 14 }} /> Concept map + 32 cards built</span>
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* TESTIMONIALS */}
      <section className="testi section">
        <div className="wrap">
          <div className="sec-head reveal">
            <span className="eyebrow">Loved by students</span>
            <h2>Revision that finally clicks</h2>
            <p>Real students using ExamSaver to turn their materials into results.</p>
          </div>
          <div className="testi-grid">
            {[
              { q: "I uploaded three weeks of lecture PDFs the night before my midterm and had a full deck in minutes. Genuinely saved me.", name: "Amara O.", role: "Med student, 2nd year", init: "A" },
              { q: "The live challenges turned revision into something my study group actually looks forward to. We quiz each other every week now.", name: "Jordan M.", role: "Law student", init: "J", delay: "1" },
              { q: "Recording lectures and getting them back as flashcards is the feature I didn't know I needed. My recall has jumped massively.", name: "Leïla B.", role: "Engineering, final year", init: "L", delay: "2" },
            ].map((t, i) => (
              <article key={i} className="testi-card reveal" data-delay={(t as any).delay}>
                <div className="t-stars">{[...Array(5)].map((_, j) => <Star key={j} />)}</div>
                <blockquote>&ldquo;{t.q}&rdquo;</blockquote>
                <div className="t-who">
                  <span className="t-avatar">{t.init}</span>
                  <span><span className="t-name">{t.name}</span><br /><span className="t-role">{t.role}</span></span>
                </div>
              </article>
            ))}
          </div>
        </div>
      </section>

      {/* FAQ */}
      <section className="faq section" id="faq">
        <div className="wrap">
          <div className="sec-head reveal">
            <span className="eyebrow">Questions answered</span>
            <h2>Frequently asked</h2>
          </div>
          <div className="faq-list reveal" data-delay="1">
            {FAQ_ITEMS.map((item, i) => (
              <div key={i} className={`faq-item${openFaq === i ? " open" : ""}`}>
                <button className="faq-q" onClick={() => setOpenFaq(openFaq === i ? null : i)}>
                  {item.q}
                  <span className="faq-icon"><Plus /></span>
                </button>
                <div
                  className="faq-a"
                  ref={(el) => { faqARef.current[i] = el; }}
                  style={{ maxHeight: openFaq === i && faqARef.current[i] ? `${faqARef.current[i]!.scrollHeight}px` : "0" }}
                >
                  <p>{item.a}</p>
                </div>
              </div>
            ))}
          </div>
        </div>
      </section>

      {/* FINAL CTA */}
      <section className="cta section">
        <div className="hero-bg"><span className="glow g1" /><span className="glow g2" /><span className="grid" /></div>
        <div className="wrap">
          <div className="cta-card reveal">
            <h2>Ready to study smarter?</h2>
            <p>Join thousands of students turning their lecture notes into results. Open it in your browser or grab the app — it&apos;s free to start.</p>
            <div className="cta-actions">
              <a href={APP_URL} target="_blank" rel="noopener noreferrer" className="btn btn-mint"><Rocket /> Open the web app</a>
            </div>
            <div className="cta-stores">
              <a href={PLAY_STORE_URL} target="_blank" rel="noopener noreferrer" className="store-badge">
                <Play /><span><span className="sb-small">Get it on</span><span className="sb-big">Google Play</span></span>
              </a>
              <a href={APP_STORE_URL} target="_blank" rel="noopener noreferrer" className="store-badge">
                <Apple /><span><span className="sb-small">Download on the</span><span className="sb-big">App Store</span></span>
              </a>
            </div>
          </div>
        </div>
      </section>

      {/* FOOTER */}
      <footer className="footer">
        <div className="wrap">
          <div className="footer-top">
            <div className="footer-about">
              <a href="#top" className="brand" onClick={(e) => scrollTo(e, "#top")}><AppIcon className="logo" /><span><span className="brand-exam">Exam</span><span className="brand-saver">Saver</span></span></a>
              <p>Turn any document into smart study tools. Flashcards, quizzes, and summaries — generated by AI in seconds.</p>
            </div>
            <div className="footer-col">
              <h5>Product</h5>
              <a href="#features" onClick={(e) => scrollTo(e, "#features")}>Features</a>
              <a href="#demo" onClick={(e) => scrollTo(e, "#demo")}>See it work</a>
              <a href="#how" onClick={(e) => scrollTo(e, "#how")}>How it works</a>
              <a href="#cases" onClick={(e) => scrollTo(e, "#cases")}>Use cases</a>
            </div>
            <div className="footer-col">
              <h5>Get the app</h5>
              <a href={APP_URL} target="_blank" rel="noopener noreferrer">Web app</a>
              <a href={PLAY_STORE_URL} target="_blank" rel="noopener noreferrer">Google Play</a>
              <a href={APP_STORE_URL} target="_blank" rel="noopener noreferrer">App Store</a>
            </div>
            <div className="footer-col">
              <h5>Company</h5>
              <Link href="/privacy">Privacy Policy</Link>
              <Link href="/terms">Terms of Service</Link>
              <a href="mailto:support@examsaverapp.com">Contact</a>
            </div>
          </div>
          <div className="footer-bottom">
            <span>© 2026 ExamSaver. All rights reserved.</span>
            <span>Made for students who&apos;d rather understand than cram.</span>
          </div>
        </div>
      </footer>
    </div>
  );
}
