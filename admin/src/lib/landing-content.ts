import type { FaqItem } from "./seo";

/**
 * Homepage FAQ copy.
 *
 * Lives here rather than in `_landing.tsx` because that file is a client
 * component: importing a plain value out of a "use client" module from a server
 * component hands back a client reference proxy, not the array, so building the
 * FAQPage structured data from it would fail at prerender time.
 */
export const FAQ_ITEMS: FaqItem[] = [
  {
    q: "What kinds of files can I upload?",
    a: "PDFs, images and photos of pages, plain or pasted text, and audio/voice recordings. ExamSaver reads them all and turns the content into study material.",
  },
  {
    q: "Is ExamSaver free to use?",
    a: "Yes — you can download and start generating study sets for free on both Android and iOS, or jump straight into the web app. Generous limits keep everyday revision free.",
  },
  {
    q: "Can I use it on the web and on my phone?",
    a: "Absolutely. Use the web app in your browser on a laptop, and the Google Play or App Store apps on the go. Your study sets stay in sync across devices.",
  },
  {
    q: "How accurate is the AI-generated content?",
    a: "The AI is tuned for study material and works directly from what you upload, so cards and summaries stay grounded in your own notes. You can always edit any card before reviewing.",
  },
  {
    q: "Can I study and compete with friends?",
    a: "Yes. Share a room code for real-time quiz battles, or run structured competitions with leaderboards for a whole class or club.",
  },
];
