import type { FaqItem } from "./seo";

/**
 * Content for the programmatic landing pages under `/[slug]`.
 *
 * These exist because the product itself is a Flutter web app that paints to a
 * <canvas> — there is no text for a crawler to read there. Search traffic has to
 * be earned on this Next.js site instead, so each entry is a real page of copy
 * targeting one exam/market, and `/[slug]/page.tsx` renders it server-side.
 *
 * Markets we care about: Nigeria (NG), the UK (GB), and the US. `global` pages
 * target tool-intent queries ("pdf to flashcards") that convert in all three.
 */

export type Market = "NG" | "GB" | "US" | "global";

export const MARKET_LABELS: Record<Market, string> = {
  NG: "Nigeria",
  GB: "United Kingdom",
  US: "United States",
  global: "For every student",
};

export type ExamPage = {
  slug: string;
  market: Market;
  /** <title>. Keep under ~60 chars of visible text where possible. */
  title: string;
  /** Meta description, ~150-160 chars. */
  description: string;
  /** The single <h1>. Should differ slightly from <title> and read naturally. */
  h1: string;
  /** Short sentence directly under the h1. */
  lede: string;
  keywords: string[];
  /** Opening prose. Each string is a paragraph. */
  intro: string[];
  benefits: { title: string; body: string }[];
  steps: { title: string; body: string }[];
  /** Optional list rendered as a chip grid — cheap, relevant long-tail coverage. */
  subjects?: { heading: string; items: string[] };
  faq: FaqItem[];
  /** Slugs of sibling pages to link to. Internal links are how these get crawled. */
  related: string[];
};

export const EXAM_PAGES: ExamPage[] = [
  /* ------------------------------- NIGERIA ------------------------------- */
  {
    slug: "jamb-cbt-practice",
    market: "NG",
    title: "JAMB CBT Practice — Turn Your Notes Into UTME Questions",
    description:
      "Practise for JAMB UTME the way the CBT actually works. Upload your notes or past questions and ExamSaver generates timed multiple-choice practice, flashcards, and summaries in seconds.",
    h1: "JAMB CBT practice built from your own study material",
    lede:
      "Upload a textbook chapter, a past-question PDF, or your class notes — get UTME-style multiple-choice practice you can sit again and again.",
    keywords: [
      "JAMB CBT practice",
      "JAMB past questions",
      "UTME practice questions",
      "JAMB study app",
      "JAMB flashcards",
      "JAMB CBT app Nigeria",
    ],
    intro: [
      "The UTME is a computer-based test, so the students who do well are usually the ones who have spent hours answering multiple-choice questions on a screen under time pressure — not the ones who only read. The problem is that good practice questions are hard to come by for every topic you need, and typing your own is slower than just revising.",
      "ExamSaver closes that gap. Point it at whatever material you already have — a scanned past-question paper, a lesson note, a PDF textbook, even a voice recording of a lesson — and it reads the content and writes practice questions from it. You get four-option MCQs with the correct answer and an explanation, plus flashcards for the definitions and formulas you keep forgetting.",
      "Because the questions come from your material, they cover your syllabus rather than a generic question bank that half-matches it. Do a chapter of Chemistry, sit the quiz, see what you missed, and repeat the ones you got wrong until they stick.",
    ],
    benefits: [
      {
        title: "Practice that matches the CBT format",
        body: "Four options, one correct answer, answered on a screen. The option order is shuffled every time you redo a set, so you learn the material instead of memorising that the answer is always B.",
      },
      {
        title: "Covers all four of your UTME subjects",
        body: "Use of English is compulsory and you pick three more. Upload material for each one and keep a separate practice set per subject, so revision stays organised as the exam gets closer.",
      },
      {
        title: "Turn past questions into repeatable drills",
        body: "Photograph or upload a past-question paper and ExamSaver extracts the content into a set you can attempt as many times as you like — not just read through once.",
      },
      {
        title: "Spaced repetition for the facts you keep losing",
        body: "Flashcards are scheduled with the SM-2 algorithm, so the cards you get wrong come back sooner and the ones you know stop wasting your time.",
      },
      {
        title: "Study on a phone, on any network",
        body: "It runs in the browser and on Android and iOS. No lab, no installation on a shared computer, no waiting for a centre to open.",
      },
      {
        title: "Compete with your classmates",
        body: "Send a friend a live challenge on the same question set and see who scores higher. It is a far more effective way to get through revision than reading alone.",
      },
    ],
    steps: [
      {
        title: "Upload your material",
        body: "A PDF, a photo of a page, typed notes, or a voice recording of a class. Handwriting and photographed pages work — the text is read with OCR.",
      },
      {
        title: "Pick what you want generated",
        body: "MCQs for CBT practice, flashcards for definitions, fill-in-the-blank for formulas, or a summary to revise the whole topic quickly.",
      },
      {
        title: "Sit the quiz and review your mistakes",
        body: "Every question shows the correct answer with an explanation afterwards, so a wrong answer teaches you something instead of just costing a mark.",
      },
      {
        title: "Redo the set until it is automatic",
        body: "Saved sets can be attempted again with the answers reshuffled, and flashcards resurface on a schedule until you have them.",
      },
    ],
    subjects: {
      heading: "Works for every UTME subject",
      items: [
        "Use of English",
        "Mathematics",
        "Physics",
        "Chemistry",
        "Biology",
        "Agricultural Science",
        "Economics",
        "Government",
        "Literature in English",
        "Christian Religious Studies",
        "Islamic Religious Studies",
        "Geography",
        "Commerce",
        "Financial Accounting",
        "History",
        "Civic Education",
      ],
    },
    faq: [
      {
        q: "Is this a bank of official JAMB past questions?",
        a: "No. ExamSaver is not affiliated with JAMB and does not publish official past papers. It generates practice questions from the material you upload — which can include past-question papers you already have, your class notes, or a textbook chapter.",
      },
      {
        q: "Can I upload a photo of a page instead of a PDF?",
        a: "Yes. Photographs of textbook pages, printed past questions, and handwritten notes are read using OCR, so you can build a practice set straight from your phone camera.",
      },
      {
        q: "How many questions can it generate from one upload?",
        a: "It depends on how much content the document contains — a dense textbook chapter produces far more than a single page of notes. You can generate more sets from the same document at any time.",
      },
      {
        q: "Does it work on a slow connection?",
        a: "Generating a set needs a connection because the AI runs in the cloud, but the upload is small and once a set is saved you can work through it without re-generating anything.",
      },
      {
        q: "Is it free?",
        a: "There is a free tier you can start on today. Paid plans lift the limits on how much you can generate, and pricing is shown in naira for users in Nigeria.",
      },
      {
        q: "Can I use it for Post-UTME too?",
        a: "Yes — the same approach works for any screening test. Upload the material your school's screening covers and generate practice from it.",
      },
    ],
    related: ["waec-practice-questions", "post-utme-past-questions", "neco-practice-questions"],
  },
  {
    slug: "waec-practice-questions",
    market: "NG",
    title: "WAEC Practice Questions & Flashcards From Your Own Notes",
    description:
      "Prepare for WASSCE without hunting for question banks. Upload notes, textbook pages, or past papers and ExamSaver builds WAEC-style objective practice, flashcards, and summaries instantly.",
    h1: "WAEC practice questions generated from your own notes",
    lede:
      "Turn the material your teacher actually taught into objective practice, flashcards, and revision summaries for WASSCE.",
    keywords: [
      "WAEC practice questions",
      "WASSCE revision",
      "WAEC past questions app",
      "WAEC flashcards",
      "WAEC study app Nigeria",
      "SS3 revision app",
    ],
    intro: [
      "WASSCE rewards two different skills: recall for the objective paper and structured explanation for the theory paper. Most revision covers neither properly, because reading a note through from top to bottom feels like work without actually testing whether anything stayed in.",
      "ExamSaver turns the material you already have into something you can be tested on. Upload a term's notes, a textbook chapter, or a past paper, and it produces objective questions with worked answers, flashcards for the terms and definitions examiners expect, and a summary that condenses the topic to what matters.",
      "It is particularly useful in the weeks before the exam, when you need to cover nine subjects and cannot afford to reread everything. Generate a set per topic, sit it, and spend your remaining time only on what you got wrong.",
    ],
    benefits: [
      {
        title: "Objective practice, straight from your syllabus",
        body: "Questions are written from the document you upload, so they follow what your school actually taught rather than a generic national question bank.",
      },
      {
        title: "Definitions that stick for the theory paper",
        body: "Flashcards handle the terminology, dates, formulas, and definitions that theory answers are graded on, and resurface them until you can produce them from memory.",
      },
      {
        title: "Nine subjects without nine notebooks",
        body: "Keep a saved set per subject and per topic. Everything stays in one library you can open on a phone between classes.",
      },
      {
        title: "Summaries for last-minute revision",
        body: "Turn a thirty-page chapter into a page you can read the night before, with the key points pulled out rather than paraphrased at length.",
      },
      {
        title: "Fill-in-the-blank for exact wording",
        body: "Useful where the mark scheme depends on a specific phrase — you practise producing the word rather than recognising it in a list.",
      },
      {
        title: "Study with your class",
        body: "Challenge a classmate to the same set and compare scores, or set up a room so a whole study group answers the same questions at once.",
      },
    ],
    steps: [
      {
        title: "Add your material",
        body: "Upload a PDF, snap a photo of your notebook, paste text, or record a voice note summarising a lesson.",
      },
      {
        title: "Generate a study set",
        body: "Choose objective questions, flashcards, fill-in-the-blank, or a summary — or generate all of them from the same document.",
      },
      {
        title: "Test yourself properly",
        body: "Answer under time pressure, then review the explanations for anything you missed.",
      },
      {
        title: "Repeat what you got wrong",
        body: "Weak cards come back sooner on a spaced-repetition schedule; saved quizzes can be redone with the options shuffled.",
      },
    ],
    subjects: {
      heading: "Common WASSCE subjects students use it for",
      items: [
        "English Language",
        "Mathematics",
        "Biology",
        "Chemistry",
        "Physics",
        "Economics",
        "Government",
        "Literature in English",
        "Agricultural Science",
        "Financial Accounting",
        "Commerce",
        "Geography",
        "Further Mathematics",
        "Civic Education",
      ],
    },
    faq: [
      {
        q: "Does ExamSaver contain official WAEC past questions?",
        a: "No. It is not affiliated with the West African Examinations Council and does not distribute official papers. It generates practice material from documents you upload, which may include past papers you already own.",
      },
      {
        q: "Can it help with the theory paper, not just objectives?",
        a: "Yes, indirectly. Flashcards and summaries build the recall and structure that theory answers need, and fill-in-the-blank practice drills exact terminology.",
      },
      {
        q: "What file types can I upload?",
        a: "PDFs, images and photos of pages, plain text you paste in, and voice recordings. Scanned and handwritten material is read with OCR.",
      },
      {
        q: "Can I share a set with my classmates?",
        a: "Yes. You can send a live challenge on a set or open a room so a group answers the same questions together.",
      },
      {
        q: "Is there a free plan?",
        a: "Yes, you can start free. Paid plans remove the generation limits, and prices are shown in naira for Nigerian users.",
      },
    ],
    related: ["jamb-cbt-practice", "neco-practice-questions", "post-utme-past-questions"],
  },
  {
    slug: "neco-practice-questions",
    market: "NG",
    title: "NECO Practice Questions & Revision App for SSCE",
    description:
      "Revise for NECO SSCE with practice questions built from your own notes. Upload a textbook chapter or lesson note and get objective questions, flashcards, and summaries in seconds.",
    h1: "NECO revision that tests you instead of just being read",
    lede:
      "Upload the notes and textbooks your school uses and turn them into SSCE practice you can sit repeatedly.",
    keywords: [
      "NECO practice questions",
      "NECO SSCE revision",
      "NECO past questions app",
      "NECO study app",
      "SSCE flashcards Nigeria",
    ],
    intro: [
      "NECO sits close enough to WAEC that most students revise for both at once, which makes efficiency the whole game. Anything that helps you find out what you do not know, quickly, is worth more than another read-through of a note you have already read twice.",
      "ExamSaver takes your existing material and generates the testing part for you. Objective questions with explanations, flashcards for the recall-heavy topics, and summaries when you need to cover a lot of ground fast.",
      "Everything you generate is saved, so a set you build in the first term is still there in the week before the exam — and it can be re-attempted with the answer options reshuffled so it tests you honestly the second time.",
    ],
    benefits: [
      {
        title: "One set of material, both exams",
        body: "The same uploads serve NECO and WAEC revision. Generate once and practise for both rather than duplicating your work.",
      },
      {
        title: "Explanations on every question",
        body: "A wrong answer shows you why it is wrong, which is the part a plain question bank usually leaves out.",
      },
      {
        title: "Built from your teacher's notes",
        body: "Upload the actual lesson notes and the questions follow them, including the emphases your school puts on particular topics.",
      },
      {
        title: "Works from a phone camera",
        body: "Photograph your notebook page and it is read with OCR — no typing anything up.",
      },
      {
        title: "Track what is improving",
        body: "Scores and streaks are kept per set so you can see which subjects are moving and which are stuck.",
      },
      {
        title: "Free to start",
        body: "Begin on the free tier and upgrade only if you hit the generation limits, with naira pricing for Nigerian users.",
      },
    ],
    steps: [
      {
        title: "Upload a note, chapter, or past paper",
        body: "PDFs, photos, pasted text, and voice recordings all work.",
      },
      {
        title: "Generate objectives, flashcards, or a summary",
        body: "Pick the format that suits the topic — recall-heavy subjects favour flashcards, calculation-heavy ones favour worked MCQs.",
      },
      {
        title: "Sit the set and read the explanations",
        body: "Review every question you missed before moving on.",
      },
      {
        title: "Come back to it",
        body: "Saved sets can be redone, and flashcards return on a spaced-repetition schedule.",
      },
    ],
    faq: [
      {
        q: "Are these official NECO questions?",
        a: "No. ExamSaver is not affiliated with the National Examinations Council and does not publish official papers. It generates practice questions from material you upload.",
      },
      {
        q: "Can I use one upload for both NECO and WAEC?",
        a: "Yes. The syllabuses overlap heavily, and a set generated from a textbook chapter is useful for both.",
      },
      {
        q: "Does it handle diagrams?",
        a: "Text in a diagram is read, but the questions generated are text-based. Diagram-heavy topics are best supported with flashcards for the labels and definitions.",
      },
      {
        q: "How long does generation take?",
        a: "Usually well under a minute for a typical chapter, depending on length and your connection.",
      },
    ],
    related: ["waec-practice-questions", "jamb-cbt-practice", "post-utme-past-questions"],
  },
  {
    slug: "post-utme-past-questions",
    market: "NG",
    title: "Post-UTME Screening Practice From Your Own Material",
    description:
      "Get ready for university Post-UTME screening. Upload your notes or a past screening paper and ExamSaver turns it into timed multiple-choice practice, flashcards, and summaries.",
    h1: "Post-UTME screening practice you can actually sit",
    lede:
      "Every university sets its own screening. Build practice from the material yours covers rather than a generic national question bank.",
    keywords: [
      "Post-UTME past questions",
      "Post UTME practice",
      "university screening test Nigeria",
      "Post-UTME app",
      "aptitude test practice Nigeria",
    ],
    intro: [
      "Post-UTME is awkward to revise for because it varies by institution. One school leans on Use of English and general knowledge, another tests your UTME subjects in more depth, and the question style shifts year to year. A generic question bank will always be a partial fit.",
      "The practical answer is to build practice from whatever material is closest to your target school's screening — a past screening paper someone shared, the departmental syllabus, or your UTME material for the subjects that are being retested.",
      "ExamSaver reads that material and writes timed multiple-choice practice from it, with an explanation on every answer. Sets are saved, so you can sit the same paper again a week later once you have forgotten the answers.",
    ],
    benefits: [
      {
        title: "Practice shaped by your school's paper",
        body: "Upload the screening material specific to the university you applied to instead of practising questions that may never come up.",
      },
      {
        title: "Timed, screen-based practice",
        body: "Most screenings are computer-based. Answering on a screen against a clock is a different skill from reading, and it is the one being tested.",
      },
      {
        title: "Fast turnaround before the date",
        body: "Screening dates are often announced at short notice. Generating a practice set takes under a minute, so a late announcement is not a disaster.",
      },
      {
        title: "Covers general knowledge and current affairs",
        body: "Paste in an article or a list of facts and it becomes flashcards, which is the fastest way to hold a lot of unrelated detail.",
      },
      {
        title: "Reuse your UTME sets",
        body: "Sets you built for the UTME are still in your library and can be re-attempted for the screening.",
      },
    ],
    steps: [
      {
        title: "Gather what your school's screening covers",
        body: "A past screening paper, the departmental syllabus, or your UTME subject notes.",
      },
      {
        title: "Upload and generate",
        body: "Produce MCQs for the test itself and flashcards for anything fact-heavy.",
      },
      {
        title: "Sit it under time pressure",
        body: "Answer on a screen with the clock running, then read the explanations.",
      },
      {
        title: "Re-attempt closer to the date",
        body: "Options are reshuffled on a redo, so the second attempt is a real test rather than a memory of the layout.",
      },
    ],
    faq: [
      {
        q: "Do you have past questions for my specific university?",
        a: "No — ExamSaver does not host a library of institutional past papers. It generates practice from documents you upload, so if you have your school's past screening paper, you can turn it into repeatable practice.",
      },
      {
        q: "Can I practise general knowledge and current affairs?",
        a: "Yes. Paste in articles or notes and generate flashcards or MCQs from them.",
      },
      {
        q: "Will it work if my screening is not computer-based?",
        a: "Yes. The recall and speed you build transfer to a paper test; only the answering interface differs.",
      },
    ],
    related: ["jamb-cbt-practice", "waec-practice-questions", "ai-quiz-generator"],
  },

  /* ------------------------------- UK ------------------------------------ */
  {
    slug: "gcse-revision-app",
    market: "GB",
    title: "GCSE Revision App — Flashcards & Quizzes From Your Notes",
    description:
      "Turn class notes, revision guides, and past paper PDFs into GCSE flashcards, quizzes, and summaries. Works with AQA, Edexcel, OCR and WJEC material for every subject.",
    h1: "A GCSE revision app that builds the resources for you",
    lede:
      "Upload your class notes or a revision guide chapter and get flashcards, quizzes, and summaries in seconds — no more making cards by hand.",
    keywords: [
      "GCSE revision app",
      "GCSE flashcards",
      "GCSE quiz generator",
      "AQA revision",
      "Edexcel revision app",
      "GCSE revision notes to flashcards",
    ],
    intro: [
      "Every teacher tells you the same thing: active recall and spaced repetition beat rereading. Very few students actually do it, because making a decent set of flashcards for ten subjects is hours of work before any revision has happened.",
      "ExamSaver removes that step. Upload the notes you took in class, a photo of a revision guide page, or the PDF your teacher put on the school portal, and it writes the cards and questions for you — then schedules them so the ones you keep getting wrong come back sooner.",
      "It is exam-board agnostic because it works from your material. If you are on AQA and your friend is on Edexcel, you each upload your own specification content and get revision that matches the paper you are actually sitting.",
    ],
    benefits: [
      {
        title: "Active recall without the admin",
        body: "The evidence for testing yourself is overwhelming; the barrier has always been the hours spent making the cards. This takes that out.",
      },
      {
        title: "Matches your exam board",
        body: "AQA, Edexcel, OCR, WJEC and Eduqas all differ in emphasis. Because questions are generated from your own specification notes, they follow the board you are entered for.",
      },
      {
        title: "Spaced repetition that schedules itself",
        body: "Cards are scheduled with the SM-2 algorithm. Anything you rate as hard returns quickly; anything you know moves further out.",
      },
      {
        title: "All ten subjects in one library",
        body: "Keep separate sets per subject and topic, and open them on a phone on the bus rather than only at a desk.",
      },
      {
        title: "Summaries for the night before",
        body: "Condense a whole topic into a page of key points when you are out of time and need to prioritise.",
      },
      {
        title: "Revise with friends",
        body: "Send a live challenge on a topic and compare scores, or run a room so a study group answers the same questions together.",
      },
    ],
    steps: [
      {
        title: "Upload your revision material",
        body: "Class notes, a revision guide page photographed on your phone, a PDF from the school portal, or a voice recording of a lesson.",
      },
      {
        title: "Choose flashcards, quiz, or summary",
        body: "Flashcards for definitions and key terms, MCQ quizzes for exam-style recall, fill-in-the-blank for precise wording, summaries for an overview.",
      },
      {
        title: "Revise and rate what you find hard",
        body: "Marking a card as difficult is what drives the scheduling — the algorithm needs your honest rating to work.",
      },
      {
        title: "Come back daily",
        body: "A short session each day beats a long one each fortnight, and the schedule tells you exactly what is due.",
      },
    ],
    subjects: {
      heading: "GCSE subjects students revise with it",
      items: [
        "Biology",
        "Chemistry",
        "Physics",
        "Combined Science",
        "Maths",
        "English Literature",
        "English Language",
        "History",
        "Geography",
        "Business Studies",
        "Computer Science",
        "Religious Studies",
        "French",
        "Spanish",
        "German",
        "Psychology",
      ],
    },
    faq: [
      {
        q: "Does it work with my exam board?",
        a: "Yes. ExamSaver generates from the material you upload rather than from a fixed question bank, so if your notes follow AQA, Edexcel, OCR, WJEC or Eduqas, the flashcards and questions follow it too.",
      },
      {
        q: "Can I photograph a revision guide instead of typing notes?",
        a: "Yes. Photos of printed pages and handwritten notes are read with OCR, so a phone camera is usually the quickest way in.",
      },
      {
        q: "Is it better than making flashcards myself?",
        a: "Writing cards yourself does have learning value, but most students never make enough of them. Generating a set in seconds and then actually testing yourself daily beats a beautiful set of twenty cards you made in March.",
      },
      {
        q: "How does the spaced repetition work?",
        a: "Cards use the SM-2 algorithm. After each card you say how well you knew it, and that rating decides how many days pass before you see it again.",
      },
      {
        q: "Can I use it on a school computer?",
        a: "Yes — it runs in a browser, and there are Android and iOS apps if you would rather revise on a phone.",
      },
      {
        q: "Is it free?",
        a: "There is a free tier to start with, and paid plans if you need more AI generation. Pricing is shown in pounds for UK users.",
      },
    ],
    related: ["a-level-revision-app", "pdf-to-flashcards", "ai-quiz-generator"],
  },
  {
    slug: "a-level-revision-app",
    market: "GB",
    title: "A-Level Revision App — Turn Notes Into Flashcards & Quizzes",
    description:
      "Revise A-Levels with flashcards, quizzes, and summaries generated from your own lecture notes, textbooks, and past paper PDFs. Built for AQA, Edexcel and OCR specifications.",
    h1: "A-Level revision generated from your own notes",
    lede:
      "A-Level content is deep and the terminology is exact. Upload what you are studying and get recall practice that holds you to it.",
    keywords: [
      "A-Level revision app",
      "A Level flashcards",
      "A-Level quiz generator",
      "sixth form revision",
      "A-Level notes to flashcards",
      "AQA A-Level revision",
    ],
    intro: [
      "The jump from GCSE to A-Level is mostly a jump in precision. Mark schemes want particular terms in particular relationships, and an answer that is roughly right often scores nothing. That makes recall practice more valuable at A-Level than it was a year earlier, not less.",
      "ExamSaver builds that practice from the material you are already working through. Upload a chapter, a set of lecture notes, or a past paper mark scheme, and it produces flashcards for the terminology, multiple-choice questions for recall under pressure, fill-in-the-blank drills for exact wording, and summaries for revisiting a topic quickly.",
      "You can also ask questions about your own documents. If a paragraph in a textbook makes no sense, the chat is grounded in that document, so the answer refers to what you uploaded rather than generic material.",
    ],
    benefits: [
      {
        title: "Precision drilling for mark-scheme language",
        body: "Fill-in-the-blank practice targets the exact terms examiners look for, which is where A-Level marks are usually lost.",
      },
      {
        title: "Handles dense, technical chapters",
        body: "Upload a full chapter and get a summary plus a question set, so you can find out what you retained rather than assuming.",
      },
      {
        title: "Chat with your own textbook",
        body: "Ask a question and get an answer grounded in the document you uploaded, with the relevant passage as the source.",
      },
      {
        title: "Spaced repetition across a two-year course",
        body: "Content from Year 12 is examined in Year 13. Scheduled cards keep first-year material alive instead of letting it disappear.",
      },
      {
        title: "One library for every subject",
        body: "Three or four A-Levels, each with its own sets, kept together and available on a phone or laptop.",
      },
      {
        title: "Revise with your class",
        body: "Challenge a classmate on a topic set or open a room for a study group session.",
      },
    ],
    steps: [
      {
        title: "Upload a chapter or your notes",
        body: "PDFs, photographed pages, pasted text, or a recording of a lecture.",
      },
      {
        title: "Generate what the topic needs",
        body: "Flashcards for terminology, MCQs for recall, fill-in-the-blank for exact phrasing, a summary for the overview.",
      },
      {
        title: "Test, review, and ask follow-ups",
        body: "Read the explanations on anything you missed, and use chat to dig into the parts of the document that are still unclear.",
      },
      {
        title: "Let the schedule carry Year 12 forward",
        body: "Older cards resurface automatically so first-year content is still there when you sit the papers.",
      },
    ],
    subjects: {
      heading: "A-Level subjects it is used for",
      items: [
        "Biology",
        "Chemistry",
        "Physics",
        "Maths",
        "Further Maths",
        "Psychology",
        "Economics",
        "History",
        "Politics",
        "Sociology",
        "Business",
        "Geography",
        "English Literature",
        "Computer Science",
        "Law",
      ],
    },
    faq: [
      {
        q: "Which exam boards does it support?",
        a: "All of them, because it generates from your material rather than a fixed bank. Upload AQA, Edexcel, OCR, WJEC or Eduqas content and the output follows your specification.",
      },
      {
        q: "Can it generate essay-style practice?",
        a: "It generates recall formats — flashcards, MCQs, fill-in-the-blank — and summaries. For essay subjects these are best used to lock in the evidence, cases, and terminology you then write with.",
      },
      {
        q: "Can I upload a past paper and mark scheme?",
        a: "Yes. Mark schemes are particularly good source material for fill-in-the-blank practice, because they contain the exact wording that scores.",
      },
      {
        q: "Does it work for university-level material too?",
        a: "Yes. The same upload-and-generate workflow is used by undergraduates for lecture slides and reading lists.",
      },
    ],
    related: ["gcse-revision-app", "university-exam-revision", "pdf-to-flashcards"],
  },
  {
    slug: "university-exam-revision",
    market: "GB",
    title: "University Exam Revision — Lecture Slides Into Study Sets",
    description:
      "Turn lecture slides, reading lists, and seminar notes into flashcards, practice questions, and summaries. Built for undergraduates revising for end-of-term and finals.",
    h1: "Turn a term of lecture slides into revision you can test yourself on",
    lede:
      "Upload the slide decks and readings you were given and get flashcards, quizzes, and summaries covering them.",
    keywords: [
      "university revision app",
      "lecture slides to flashcards",
      "undergraduate exam revision",
      "study app for university",
      "revision app for finals",
    ],
    intro: [
      "A university module is typically ten or twelve lecture decks, a reading list, and seminar notes, revised in a fortnight. Reading all of it again is not realistic and is not effective either. What works is finding out fast what you cannot recall, then fixing only that.",
      "ExamSaver takes the slides and readings you already have and produces the testing layer. Flashcards for definitions and named studies, multiple-choice questions for recall under time pressure, and summaries so you can re-enter a topic quickly weeks after the lecture.",
      "For long reading-list PDFs, chat with the document is often more useful than another read: ask what the argument of a chapter is, or what a term means in that author's usage, and get an answer grounded in the file rather than the open internet.",
    ],
    benefits: [
      {
        title: "Built for slide decks and PDFs",
        body: "Upload a lecture deck exported to PDF and get a set covering it, without retyping anything.",
      },
      {
        title: "Cover a whole module quickly",
        body: "Generate a set per lecture, sit them all, and you have a map of what you know before you decide where to spend revision time.",
      },
      {
        title: "Ask questions of your reading",
        body: "Chat is grounded in the document you uploaded, so answers cite the source material rather than inventing context.",
      },
      {
        title: "Retain across a whole year",
        body: "Spaced repetition keeps first-term material available for finals instead of letting it decay.",
      },
      {
        title: "Works for any discipline",
        body: "Law cases, medical terminology, economics models, engineering formulas — anything that comes as text or slides.",
      },
      {
        title: "Revise with your cohort",
        body: "Share a live challenge on a set, or run a room so a seminar group answers the same questions together.",
      },
    ],
    steps: [
      {
        title: "Export your slides and upload them",
        body: "PDF decks, reading PDFs, pasted notes, or a recording of the lecture itself.",
      },
      {
        title: "Generate per lecture or per topic",
        body: "Keeping sets small and topic-shaped makes them far easier to revisit than one enormous set.",
      },
      {
        title: "Test, then read only what you missed",
        body: "Use the results to decide where the remaining revision time goes.",
      },
      {
        title: "Keep the schedule running",
        body: "Ten minutes a day across a term is worth more than a week of cramming, and the app tells you what is due.",
      },
    ],
    faq: [
      {
        q: "Can it read lecture slides directly?",
        a: "Yes — export the deck to PDF and upload it. Text on the slides is read directly, and images of text are handled with OCR.",
      },
      {
        q: "How long can a document be?",
        a: "Long documents are supported; very large files are processed in sections. If a reading is enormous, uploading it a chapter at a time produces tighter, more useful sets.",
      },
      {
        q: "Is the chat answering from my document or from the internet?",
        a: "From your document. It uses retrieval over the file you uploaded, so answers stay grounded in your own material.",
      },
      {
        q: "Can I record a lecture and use that?",
        a: "Yes, voice recordings are transcribed and can be turned into study sets — subject to your institution's rules on recording lectures.",
      },
    ],
    related: ["a-level-revision-app", "lecture-notes-to-study-guide", "pdf-to-flashcards"],
  },

  /* ------------------------------- USA ----------------------------------- */
  {
    slug: "sat-prep-flashcards",
    market: "US",
    title: "SAT Prep Flashcards & Practice Questions From Your Material",
    description:
      "Build SAT prep around your own review books and class notes. Upload a chapter and get flashcards, timed multiple-choice practice, and summaries for Reading, Writing, and Math.",
    h1: "SAT prep flashcards built from the material you already own",
    lede:
      "Upload a prep book chapter, a vocabulary list, or your class notes and turn them into timed practice and spaced-repetition cards.",
    keywords: [
      "SAT prep flashcards",
      "SAT practice questions",
      "digital SAT prep app",
      "SAT vocabulary flashcards",
      "SAT study app",
    ],
    intro: [
      "Most students preparing for the SAT already own more material than they will ever get through — a prep book, a stack of school handouts, a vocabulary list someone shared. The bottleneck is not content, it is turning that content into repetitions.",
      "ExamSaver does that conversion. Upload a chapter of a review book or a set of notes and it produces multiple-choice practice with explanations, flashcards for vocabulary and math rules, and summaries when you want the shape of a topic rather than the detail.",
      "The digital SAT is adaptive and taken on a screen, which puts a premium on answering accurately and quickly under time pressure. Practising on a screen against a clock is closer to the real thing than working through a book with a pencil.",
    ],
    benefits: [
      {
        title: "Screen-based, timed practice",
        body: "The SAT is digital and adaptive. Practising on a screen builds the pacing the test actually measures.",
      },
      {
        title: "Vocabulary that sticks",
        body: "Paste a word list and get a spaced-repetition deck. Words you keep missing come back sooner; words you know stop appearing.",
      },
      {
        title: "Math rules as recall, not rereading",
        body: "Formulas, identities, and rules turn into flashcards and fill-in-the-blank drills so you can produce them under pressure.",
      },
      {
        title: "Explanations on every question",
        body: "Reviewing why an answer was wrong is where score improvement comes from, so it is built into the flow.",
      },
      {
        title: "Retake sets honestly",
        body: "Answer options are reshuffled on a redo, so a second attempt tests knowledge rather than recall of the layout.",
      },
      {
        title: "Works alongside official practice",
        body: "Use it for drilling content and vocabulary between full-length official practice tests.",
      },
    ],
    steps: [
      {
        title: "Upload a chapter or a word list",
        body: "PDF, a photo of a page, or text pasted straight in.",
      },
      {
        title: "Generate practice and flashcards",
        body: "MCQs for timed drilling, flashcards for vocabulary and formulas, summaries for topic overviews.",
      },
      {
        title: "Drill on a clock",
        body: "Answer against time, then read every explanation for the ones you missed.",
      },
      {
        title: "Let the schedule handle review",
        body: "Spaced repetition brings weak cards back automatically over the weeks before your test date.",
      },
    ],
    faq: [
      {
        q: "Are these real SAT questions?",
        a: "No. ExamSaver is not affiliated with the College Board and does not reproduce official test items. It generates practice questions from material you upload, and is best used alongside official practice tests.",
      },
      {
        q: "Does it cover the digital SAT format?",
        a: "It generates screen-based, timed multiple-choice practice, which mirrors how the digital SAT is answered. It does not replicate the adaptive module structure of the official test.",
      },
      {
        q: "Can I use it for the ACT as well?",
        a: "Yes. The workflow is the same — upload the material you are studying and generate practice from it.",
      },
      {
        q: "Can I import a vocabulary list?",
        a: "Yes. Paste the list in as text and generate a flashcard deck from it directly.",
      },
    ],
    related: ["ap-exam-study-guide", "nclex-flashcards", "ai-quiz-generator"],
  },
  {
    slug: "ap-exam-study-guide",
    market: "US",
    title: "AP Exam Study Guide Generator — Notes Into Practice Questions",
    description:
      "Turn AP class notes, textbook chapters, and review books into flashcards, multiple-choice practice, and summaries. Works for every AP subject, from Biology to US History.",
    h1: "AP exam study guides generated from your class material",
    lede:
      "Upload a textbook chapter or a set of class notes and get a study guide, flashcards, and multiple-choice practice for it.",
    keywords: [
      "AP exam study guide",
      "AP practice questions",
      "AP flashcards",
      "AP exam prep app",
      "AP US History flashcards",
      "AP Biology practice",
    ],
    intro: [
      "AP courses run all year and the exam arrives in May, by which point the material from September has usually gone. The students who score well are the ones who kept reviewing old units instead of only studying whatever the class covered last week.",
      "ExamSaver makes that review cheap. Generate a study set from each unit as you finish it, and spaced repetition brings the older units back on its own schedule. By April you are reviewing rather than relearning.",
      "Each set includes multiple-choice practice with explanations, flashcards for the terms, people, and dates that AP questions lean on, and a summary you can read in a few minutes to get back into a unit.",
    ],
    benefits: [
      {
        title: "Beat the September-to-May decay",
        body: "Scheduled review keeps early units alive across the whole course instead of forcing a relearn in the spring.",
      },
      {
        title: "Unit-by-unit study guides",
        body: "Generate a summary and question set per unit so revision is organised the way the course is.",
      },
      {
        title: "Multiple choice with explanations",
        body: "AP multiple choice rewards precision. Every generated question comes with the reasoning for the correct answer.",
      },
      {
        title: "Strong for fact-dense subjects",
        body: "US History, World History, Government, Psychology and Biology all reward exactly the kind of recall flashcards are best at.",
      },
      {
        title: "Use your own textbook",
        body: "Questions come from the chapter you upload, so they match the book your class is taught from.",
      },
      {
        title: "Study with classmates",
        body: "Challenge a friend on a unit set or open a room so a study group answers the same questions at once.",
      },
    ],
    steps: [
      {
        title: "Upload a unit's material",
        body: "Textbook chapter PDF, photographed notes, a review book page, or pasted text.",
      },
      {
        title: "Generate a study guide and question set",
        body: "Summary for the overview, flashcards for terms, MCQs for practice.",
      },
      {
        title: "Test and review the explanations",
        body: "Focus your rereading on what the results say you actually missed.",
      },
      {
        title: "Keep older units in rotation",
        body: "Spaced repetition surfaces earlier units automatically as the May exam approaches.",
      },
    ],
    subjects: {
      heading: "AP subjects it works well for",
      items: [
        "AP Biology",
        "AP Chemistry",
        "AP Physics",
        "AP US History",
        "AP World History",
        "AP European History",
        "AP US Government",
        "AP Psychology",
        "AP Human Geography",
        "AP Environmental Science",
        "AP Macroeconomics",
        "AP Microeconomics",
        "AP English Language",
        "AP English Literature",
        "AP Statistics",
      ],
    },
    faq: [
      {
        q: "Are these official College Board questions?",
        a: "No. ExamSaver is not affiliated with the College Board and does not reproduce official AP items. It generates practice from material you upload.",
      },
      {
        q: "Can it write free-response practice?",
        a: "It generates recall formats and summaries rather than graded FRQ practice. Those formats are most useful for locking in the evidence and terminology you then write FRQs with.",
      },
      {
        q: "How should I use it across the school year?",
        a: "Generate a set at the end of each unit and let spaced repetition handle the review. That is far more effective than generating everything in April.",
      },
      {
        q: "Does it work for AP Calculus or Statistics?",
        a: "Yes for definitions, rules, and conceptual questions. Multi-step computation is better practised with worked problems from your textbook.",
      },
    ],
    related: ["sat-prep-flashcards", "lecture-notes-to-study-guide", "pdf-to-flashcards"],
  },
  {
    slug: "nclex-flashcards",
    market: "US",
    title: "NCLEX Flashcards & Practice Questions From Your Notes",
    description:
      "Turn nursing lecture notes, review books, and drug lists into NCLEX-style practice questions, flashcards, and summaries with spaced repetition built in.",
    h1: "NCLEX flashcards and practice built from your nursing notes",
    lede:
      "Pharmacology, lab values, and disease processes turned into recall practice you can run daily on your phone.",
    keywords: [
      "NCLEX flashcards",
      "NCLEX practice questions",
      "nursing school study app",
      "pharmacology flashcards",
      "NCLEX-RN prep",
      "nursing lecture notes to flashcards",
    ],
    intro: [
      "Nursing school is a volume problem. Drug classes, side effects, lab values, and disease processes accumulate faster than anyone can hold them, and the NCLEX expects all of it at once at the end.",
      "Spaced repetition is the standard answer, and it works — but only if the deck exists. Building a pharmacology deck by hand is weeks of typing that most students never finish.",
      "ExamSaver builds it from your material. Upload lecture notes, a drug list, or a review book chapter, and get flashcards scheduled by the SM-2 algorithm plus multiple-choice practice with explanations for each answer.",
    ],
    benefits: [
      {
        title: "Pharmacology decks without the typing",
        body: "Upload a drug list or a pharmacology lecture and get a deck covering classes, indications, and adverse effects.",
      },
      {
        title: "Lab values on a schedule",
        body: "Normal ranges are pure recall and decay fast. Scheduled cards keep them available through the whole programme.",
      },
      {
        title: "Practice questions with reasoning",
        body: "Every generated question explains the correct answer, which matters more than the score on any one attempt.",
      },
      {
        title: "Review during clinicals",
        body: "It runs on the phone, so review fits into the gaps in a clinical day instead of requiring a desk.",
      },
      {
        title: "Keep semester one alive",
        body: "Content from early semesters is examined at the end. Spaced repetition stops it disappearing in between.",
      },
      {
        title: "Study with your cohort",
        body: "Send a live challenge on a topic set or run a room for a group review session.",
      },
    ],
    steps: [
      {
        title: "Upload nursing material",
        body: "Lecture notes, a drug list, a review book chapter, or a recording of a lecture.",
      },
      {
        title: "Generate cards and questions",
        body: "Flashcards for drugs and values, MCQs for applied practice, summaries for disease processes.",
      },
      {
        title: "Review daily, rate honestly",
        body: "The schedule depends on your rating of each card, so being honest about what you did not know is what makes it work.",
      },
      {
        title: "Build toward the exam",
        body: "By the time you sit the NCLEX you are maintaining recall rather than trying to build it.",
      },
    ],
    faq: [
      {
        q: "Is this affiliated with the NCSBN or an official NCLEX product?",
        a: "No. ExamSaver is not affiliated with the NCSBN and does not reproduce official NCLEX items. It generates study material from documents you upload.",
      },
      {
        q: "Does it generate Next Gen NCLEX case study items?",
        a: "It generates standard multiple-choice, flashcard, and fill-in-the-blank practice from your material. It does not replicate NGN case-study item types.",
      },
      {
        q: "Can it handle a long pharmacology drug list?",
        a: "Yes. Paste or upload the list and it becomes a deck. Very long lists are best split by drug class so each deck stays manageable.",
      },
      {
        q: "Can I use it for the HESI or ATI exams?",
        a: "Yes — the workflow is the same, and material for those exams generates study sets just as well.",
      },
    ],
    related: ["university-exam-revision", "lecture-notes-to-study-guide", "ap-exam-study-guide"],
  },

  /* ------------------------------ GLOBAL --------------------------------- */
  {
    slug: "pdf-to-flashcards",
    market: "global",
    title: "PDF to Flashcards — Convert Any PDF Into a Study Deck",
    description:
      "Upload a PDF and get a flashcard deck in seconds. ExamSaver reads textbooks, lecture slides, and scanned notes and writes the cards for you, with spaced repetition built in.",
    h1: "Convert any PDF into a flashcard deck",
    lede:
      "Textbook chapters, lecture slides, scanned handouts — upload the file and the cards are written for you.",
    keywords: [
      "PDF to flashcards",
      "convert PDF to flashcards",
      "flashcard maker from PDF",
      "AI flashcard generator",
      "turn notes into flashcards",
    ],
    intro: [
      "Making flashcards by hand is the single biggest reason students abandon spaced repetition. The method works; the data entry is what kills it. A chapter that takes forty minutes to read takes two hours to turn into cards.",
      "ExamSaver reads the PDF and writes the deck. It pulls out the definitions, terms, relationships, and facts worth remembering and puts them on cards, front and back, ready to review. Scanned pages and photographs work too — text in images is read with OCR.",
      "From there the cards go into a spaced-repetition schedule. Rate each card as you review it and the algorithm decides when you see it next, so difficult cards come back quickly and easy ones stop taking up your time.",
    ],
    benefits: [
      {
        title: "Seconds instead of hours",
        body: "A deck for a chapter is generated in well under a minute, which is the difference between using spaced repetition and only intending to.",
      },
      {
        title: "Scanned and handwritten pages work",
        body: "OCR reads photographed textbook pages and handwritten notes, so you do not need a clean digital source.",
      },
      {
        title: "More than flashcards from the same file",
        body: "The same upload can also produce multiple-choice quizzes, fill-in-the-blank practice, and a summary.",
      },
      {
        title: "SM-2 spaced repetition included",
        body: "Cards are scheduled, not just stored, so review time goes where it is actually needed.",
      },
      {
        title: "Everything stays in one library",
        body: "Decks are saved per document and per topic and sync between the web app and your phone.",
      },
    ],
    steps: [
      { title: "Upload the PDF", body: "Drag it in on the web app or pick it from your phone." },
      { title: "Generate flashcards", body: "The document is read and a deck is written from it." },
      { title: "Review and rate", body: "Say how well you knew each card; that drives the schedule." },
      { title: "Come back when cards are due", body: "The app tracks what needs reviewing and when." },
    ],
    faq: [
      {
        q: "What file types are supported besides PDF?",
        a: "Images and photos of pages, plain text pasted in, and voice recordings, which are transcribed before generation.",
      },
      {
        q: "Does it work on scanned or handwritten pages?",
        a: "Yes. Text in images is extracted with OCR. Very messy handwriting will produce weaker results than clean print.",
      },
      {
        q: "Can I edit the generated cards?",
        a: "Yes. Generated decks are a starting point and you can adjust them.",
      },
      {
        q: "How long can the PDF be?",
        a: "Long documents work; extremely large ones are processed in sections. Uploading a chapter at a time usually gives tighter, more useful decks than a whole book at once.",
      },
    ],
    related: ["ai-quiz-generator", "lecture-notes-to-study-guide", "gcse-revision-app"],
  },
  {
    slug: "ai-quiz-generator",
    market: "global",
    title: "AI Quiz Generator — Make a Quiz From Any Document",
    description:
      "Generate multiple-choice quizzes from any document in seconds. Upload notes, a PDF, or a textbook chapter and get questions with answers and explanations you can retake anytime.",
    h1: "Generate a quiz from any document",
    lede:
      "Upload notes, a chapter, or a slide deck and get multiple-choice questions with explanations — ready to sit immediately.",
    keywords: [
      "AI quiz generator",
      "quiz generator from PDF",
      "MCQ generator",
      "make a quiz from notes",
      "test generator from document",
    ],
    intro: [
      "Testing yourself is the most reliable way to find out what you actually know, and it is consistently more effective than rereading. The catch is that you cannot write your own questions without already knowing the answers, which defeats the point.",
      "ExamSaver writes them for you. Upload a document and it produces multiple-choice questions drawn from the content, each with the correct answer and an explanation. You sit the quiz cold, and the results tell you where the gaps are.",
      "Sets are saved and can be retaken. The answer options are reshuffled on each attempt, so the second sitting tests the material rather than your memory of where the right answer sat on the screen.",
    ],
    benefits: [
      {
        title: "Questions from your material",
        body: "Nothing generic — the quiz covers what your document covers, at the level your document pitches it.",
      },
      {
        title: "Explanations on every answer",
        body: "The review afterwards is where the learning happens, so each question explains why the correct answer is correct.",
      },
      {
        title: "Shuffled retakes",
        body: "Option order changes between attempts, so a redo is a genuine test.",
      },
      {
        title: "Multiple formats from one upload",
        body: "The same document can also produce flashcards, fill-in-the-blank practice, and a summary.",
      },
      {
        title: "Challenge someone else to it",
        body: "Send a live head-to-head on the same quiz, or open a room so a group answers together in real time.",
      },
    ],
    steps: [
      { title: "Upload a document", body: "PDF, photo, pasted text, or a voice recording." },
      { title: "Generate the quiz", body: "Multiple-choice questions are written from the content." },
      { title: "Sit it and review", body: "Read the explanation for anything you missed." },
      { title: "Retake or challenge a friend", body: "Sets are saved, reshuffled, and shareable." },
    ],
    faq: [
      {
        q: "How many questions does it generate?",
        a: "It depends on how much substance the document contains. You can generate additional sets from the same document if you want more.",
      },
      {
        q: "Can I share the quiz with other people?",
        a: "Yes. You can send a live challenge to a friend, or open a room where a group answers the same questions at the same time.",
      },
      {
        q: "Are the answers always right?",
        a: "The questions are generated from your document and are accurate in the large majority of cases, but AI output should be checked against your source material where a detail matters.",
      },
      {
        q: "Can teachers use it to make class quizzes?",
        a: "Yes. Upload the material you taught, generate a set, and open a room so the class answers it together.",
      },
    ],
    related: ["pdf-to-flashcards", "lecture-notes-to-study-guide", "jamb-cbt-practice"],
  },
  {
    slug: "lecture-notes-to-study-guide",
    market: "global",
    title: "Lecture Notes to Study Guide — AI Summaries in Seconds",
    description:
      "Turn messy lecture notes into a clean study guide. ExamSaver summarises your notes, slides, and recordings into key points, then generates flashcards and quizzes from them.",
    h1: "Turn lecture notes into a study guide",
    lede:
      "Summarise a lecture, a chapter, or a term of notes into the points that matter — then test yourself on them.",
    keywords: [
      "lecture notes to study guide",
      "AI summary generator",
      "summarise lecture notes",
      "study guide generator",
      "notes summariser for students",
    ],
    intro: [
      "Notes taken live during a lecture are rarely usable as revision material. They are fragmentary, out of order, and full of things that made sense at the time. Rewriting them properly is the step everyone knows they should do and almost nobody does.",
      "ExamSaver does the rewrite. Upload your notes, the slide deck, or even a recording of the lecture, and it produces a summary organised around the key points — short enough to read before a seminar, complete enough to revise from.",
      "The summary is a starting point rather than the end. From the same upload you can generate flashcards for the terms, multiple-choice practice, and fill-in-the-blank drills, so you move from reading the guide to being tested on it.",
    ],
    benefits: [
      {
        title: "Readable output from messy input",
        body: "Fragmentary live notes, photographed whiteboards, and slide decks all become structured key points.",
      },
      {
        title: "Recordings become text",
        body: "Record a lecture, upload the audio, and it is transcribed and summarised — useful when a lecturer moves faster than you can write.",
      },
      {
        title: "Summary plus testing, from one file",
        body: "The same document produces flashcards and quizzes, so reading is immediately followed by recall.",
      },
      {
        title: "Fast re-entry into old topics",
        body: "Weeks later, the summary gets you back into a topic in minutes instead of an hour.",
      },
      {
        title: "Ask the document questions",
        body: "Chat is grounded in your upload, so you can clarify a point without leaving your own material.",
      },
    ],
    steps: [
      { title: "Upload notes, slides, or a recording", body: "PDFs, photos, pasted text, and audio all work." },
      { title: "Generate a summary", body: "The content is condensed into organised key points." },
      { title: "Generate flashcards and a quiz", body: "Move from reading the guide to testing yourself on it." },
      { title: "Revisit on a schedule", body: "Spaced repetition keeps the material available weeks later." },
    ],
    faq: [
      {
        q: "Can it summarise an audio recording of a lecture?",
        a: "Yes. Audio is transcribed first, then summarised. Check your institution's rules on recording lectures before you do.",
      },
      {
        q: "How long is the summary?",
        a: "It is proportional to the source — a single lecture condenses to a short set of key points, while a full chapter produces a longer guide.",
      },
      {
        q: "Can I summarise several lectures at once?",
        a: "Summarising one document at a time gives sharper results. Upload each lecture separately and keep the guides in one topic library.",
      },
      {
        q: "Does it keep technical terminology?",
        a: "Yes — summaries preserve the terms your assessment will use rather than paraphrasing them away.",
      },
    ],
    related: ["pdf-to-flashcards", "ai-quiz-generator", "university-exam-revision"],
  },
];

export const EXAM_PAGE_SLUGS = EXAM_PAGES.map((p) => p.slug);

export function getExamPage(slug: string): ExamPage | undefined {
  return EXAM_PAGES.find((p) => p.slug === slug);
}

/** Pages grouped by market, in the order the markets should be presented. */
export function examPagesByMarket(): { market: Market; pages: ExamPage[] }[] {
  const order: Market[] = ["NG", "GB", "US", "global"];
  return order
    .map((market) => ({ market, pages: EXAM_PAGES.filter((p) => p.market === market) }))
    .filter((group) => group.pages.length > 0);
}
