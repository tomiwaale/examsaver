import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { Rocket, Check } from "lucide-react";

import "../landing.css";
import "./guide.css";
import { JsonLd } from "@/components/JsonLd";
import { MarketingHeader } from "@/components/marketing/MarketingHeader";
import { MarketingFooter } from "@/components/marketing/MarketingFooter";
import { EXAM_PAGES, MARKET_LABELS, getExamPage } from "@/lib/exam-pages";
import {
  APP_URL,
  breadcrumbJsonLd,
  faqJsonLd,
  pageMetadata,
  softwareApplicationJsonLd,
} from "@/lib/seo";

/**
 * Only the slugs in EXAM_PAGES resolve here. `dynamicParams = false` makes any
 * other path a real 404 instead of letting this dynamic segment swallow unknown
 * URLs and hand crawlers an endless supply of soft-404s.
 */
export const dynamicParams = false;

export function generateStaticParams() {
  return EXAM_PAGES.map((page) => ({ slug: page.slug }));
}

type Props = { params: { slug: string } };

export function generateMetadata({ params }: Props): Metadata {
  const page = getExamPage(params.slug);
  if (!page) return {};

  return pageMetadata({
    title: page.title,
    description: page.description,
    path: `/${page.slug}`,
    keywords: page.keywords,
  });
}

export default function GuidePage({ params }: Props) {
  const page = getExamPage(params.slug);
  if (!page) notFound();

  const related = page.related
    .map((slug) => getExamPage(slug))
    .filter((p): p is NonNullable<typeof p> => Boolean(p));

  return (
    <div className="lp guide">
      <JsonLd
        data={[
          softwareApplicationJsonLd(),
          faqJsonLd(page.faq),
          breadcrumbJsonLd([
            { name: "Home", path: "/" },
            { name: page.h1, path: `/${page.slug}` },
          ]),
        ]}
      />

      <MarketingHeader />

      {/* HERO */}
      <section className="guide-hero">
        <div className="hero-bg">
          <span className="glow g1" />
          <span className="glow g2" />
          <span className="grid" />
        </div>
        <div className="wrap guide-hero-inner">
          <nav className="guide-crumbs" aria-label="Breadcrumb">
            <Link href="/">Home</Link>
            <span aria-hidden="true">/</span>
            <span>{MARKET_LABELS[page.market]}</span>
          </nav>
          <h1>{page.h1}</h1>
          <p className="guide-lede">{page.lede}</p>
          <div className="guide-hero-actions">
            <a href={APP_URL} target="_blank" rel="noopener noreferrer" className="btn btn-mint">
              <Rocket /> Open the web app
            </a>
            <a href="#how-it-works" className="btn btn-outline">
              How it works
            </a>
          </div>
        </div>
      </section>

      {/* INTRO PROSE */}
      <section className="guide-section guide-intro">
        <div className="wrap guide-narrow">
          {page.intro.map((paragraph, i) => (
            <p key={i}>{paragraph}</p>
          ))}
        </div>
      </section>

      {/* BENEFITS */}
      <section className="guide-section guide-benefits">
        <div className="wrap">
          <div className="sec-head">
            <span className="eyebrow">Why it works</span>
            <h2>What you get</h2>
          </div>
          <div className="guide-grid">
            {page.benefits.map((benefit) => (
              <article key={benefit.title} className="guide-card">
                <span className="guide-card-icon" aria-hidden="true">
                  <Check />
                </span>
                <h3>{benefit.title}</h3>
                <p>{benefit.body}</p>
              </article>
            ))}
          </div>
        </div>
      </section>

      {/* STEPS */}
      <section className="guide-section guide-steps" id="how-it-works">
        <div className="wrap">
          <div className="sec-head">
            <span className="eyebrow">Step by step</span>
            <h2>How to use it</h2>
          </div>
          <ol className="guide-step-list">
            {page.steps.map((step, i) => (
              <li key={step.title}>
                <span className="guide-step-num">{i + 1}</span>
                <div>
                  <h3>{step.title}</h3>
                  <p>{step.body}</p>
                </div>
              </li>
            ))}
          </ol>
        </div>
      </section>

      {/* SUBJECTS */}
      {page.subjects && (
        <section className="guide-section guide-subjects">
          <div className="wrap">
            <div className="sec-head">
              <span className="eyebrow">Coverage</span>
              <h2>{page.subjects.heading}</h2>
            </div>
            <ul className="guide-chips">
              {page.subjects.items.map((item) => (
                <li key={item}>{item}</li>
              ))}
            </ul>
          </div>
        </section>
      )}

      {/* FAQ — native <details> so the answers are in the HTML without any JS */}
      <section className="guide-section guide-faq">
        <div className="wrap">
          <div className="sec-head">
            <span className="eyebrow">Questions answered</span>
            <h2>Frequently asked</h2>
          </div>
          <div className="guide-faq-list">
            {page.faq.map((item) => (
              <details key={item.q}>
                <summary>{item.q}</summary>
                <p>{item.a}</p>
              </details>
            ))}
          </div>
        </div>
      </section>

      {/* RELATED */}
      {related.length > 0 && (
        <section className="guide-section guide-related">
          <div className="wrap">
            <div className="sec-head">
              <span className="eyebrow">Keep reading</span>
              <h2>Related study guides</h2>
            </div>
            <div className="guide-related-list">
              {related.map((item) => (
                <Link key={item.slug} href={`/${item.slug}`} className="guide-related-card">
                  <span className="guide-related-market">{MARKET_LABELS[item.market]}</span>
                  <h3>{item.h1}</h3>
                  <p>{item.lede}</p>
                </Link>
              ))}
            </div>
          </div>
        </section>
      )}

      {/* CTA */}
      <section className="guide-section guide-cta">
        <div className="hero-bg">
          <span className="glow g1" />
          <span className="glow g2" />
          <span className="grid" />
        </div>
        <div className="wrap">
          <div className="guide-cta-card">
            <h2>Start with one document</h2>
            <p>
              Upload a chapter, a set of notes, or a past paper and see what comes back. It&apos;s
              free to start.
            </p>
            <a href={APP_URL} target="_blank" rel="noopener noreferrer" className="btn btn-mint">
              <Rocket /> Open the web app
            </a>
          </div>
        </div>
      </section>

      <MarketingFooter />
    </div>
  );
}
