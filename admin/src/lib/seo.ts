import type { Metadata } from "next";

/**
 * Canonical origin for the marketing site. The apex domain redirects to `www`,
 * so every canonical/OG/sitemap URL must be built from the `www` host —
 * pointing them at the apex would send crawlers through an extra redirect hop.
 */
export const SITE_URL = "https://www.examsaverapp.com";

/** The Flutter web app. Deliberately kept out of the index — see its robots.txt. */
export const APP_URL = "https://app.examsaverapp.com";

export const SITE_NAME = "ExamSaver";
export const SITE_TAGLINE = "Turn any document into smart study tools";
export const SUPPORT_EMAIL = "support@examsaverapp.com";

export const OG_IMAGE = {
  url: "/og-image.png",
  width: 1200,
  height: 630,
  alt: "ExamSaver — turn your notes into flashcards, quizzes, and summaries",
};

/** Countries we actively target. Used for Organization schema `areaServed`. */
export const TARGET_COUNTRIES = ["NG", "GB", "US"] as const;

export function absoluteUrl(path = "/"): string {
  return new URL(path, SITE_URL).toString();
}

type PageMetaInput = {
  title: string;
  description: string;
  /** Site-relative path, e.g. "/waec-practice-questions". */
  path: string;
  keywords?: string[];
  image?: string;
  noindex?: boolean;
};

/**
 * Builds page metadata with a self-referencing canonical. Every indexable page
 * needs one: the app is served from two hostnames and Vercel also exposes
 * preview URLs, so without it Google is free to pick the wrong one.
 */
export function pageMetadata({
  title,
  description,
  path,
  keywords,
  image,
  noindex,
}: PageMetaInput): Metadata {
  const url = absoluteUrl(path);
  const ogImage = image ? { ...OG_IMAGE, url: image } : OG_IMAGE;

  return {
    // `absolute` opts out of the root layout's "%s | ExamSaver" template — these
    // titles are already written to length, and the suffix would push them past
    // the point where Google truncates.
    title: { absolute: title },
    description,
    keywords,
    alternates: { canonical: url },
    robots: noindex
      ? { index: false, follow: false, googleBot: { index: false, follow: false } }
      : undefined,
    openGraph: {
      type: "website",
      url,
      siteName: SITE_NAME,
      title,
      description,
      images: [ogImage],
      locale: "en_US",
    },
    twitter: {
      card: "summary_large_image",
      title,
      description,
      images: [ogImage.url],
    },
  };
}

/** Metadata for pages that must never be indexed (dashboard, auth, guest rooms). */
export function noindexMetadata(title: string, description?: string): Metadata {
  return {
    title,
    description,
    robots: {
      index: false,
      follow: false,
      nocache: true,
      googleBot: { index: false, follow: false },
    },
  };
}

/* -------------------------------------------------------------------------- */
/*  JSON-LD                                                                    */
/* -------------------------------------------------------------------------- */

export function organizationJsonLd() {
  return {
    "@context": "https://schema.org",
    "@type": "Organization",
    "@id": `${SITE_URL}/#organization`,
    name: SITE_NAME,
    url: SITE_URL,
    logo: absoluteUrl("/icon-512.png"),
    description:
      "ExamSaver turns lecture notes, PDFs, textbook pages, and voice recordings into AI-generated flashcards, MCQ quizzes, and summaries.",
    email: SUPPORT_EMAIL,
    areaServed: TARGET_COUNTRIES.map((c) => ({ "@type": "Country", identifier: c })),
    contactPoint: {
      "@type": "ContactPoint",
      contactType: "customer support",
      email: SUPPORT_EMAIL,
      availableLanguage: ["en"],
    },
  };
}

export function websiteJsonLd() {
  return {
    "@context": "https://schema.org",
    "@type": "WebSite",
    "@id": `${SITE_URL}/#website`,
    name: SITE_NAME,
    url: SITE_URL,
    inLanguage: "en",
    publisher: { "@id": `${SITE_URL}/#organization` },
  };
}

export function softwareApplicationJsonLd() {
  return {
    "@context": "https://schema.org",
    "@type": "SoftwareApplication",
    "@id": `${SITE_URL}/#app`,
    name: SITE_NAME,
    applicationCategory: "EducationalApplication",
    operatingSystem: "Web, Android, iOS",
    url: SITE_URL,
    installUrl: APP_URL,
    description:
      "AI-powered exam prep. Upload notes, PDFs, images, or voice recordings and get flashcards, MCQ practice, fill-in-the-blank drills, and summaries instantly.",
    inLanguage: "en",
    publisher: { "@id": `${SITE_URL}/#organization` },
    offers: {
      "@type": "Offer",
      price: "0",
      priceCurrency: "USD",
      description: "Free to start, with paid plans for unlimited AI generation.",
    },
    featureList: [
      "AI flashcard generator",
      "MCQ quiz generator from PDF",
      "Fill-in-the-blank practice",
      "AI summaries of lecture notes",
      "Spaced repetition scheduling",
      "Chat with your documents",
      "Live quiz challenges against friends",
    ],
  };
}

export type FaqItem = { q: string; a: string };

export function faqJsonLd(items: FaqItem[]) {
  return {
    "@context": "https://schema.org",
    "@type": "FAQPage",
    mainEntity: items.map(({ q, a }) => ({
      "@type": "Question",
      name: q,
      acceptedAnswer: { "@type": "Answer", text: a },
    })),
  };
}

export function breadcrumbJsonLd(trail: { name: string; path: string }[]) {
  return {
    "@context": "https://schema.org",
    "@type": "BreadcrumbList",
    itemListElement: trail.map((item, i) => ({
      "@type": "ListItem",
      position: i + 1,
      name: item.name,
      item: absoluteUrl(item.path),
    })),
  };
}
