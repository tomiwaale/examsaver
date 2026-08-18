import Link from "next/link";
import { AppIcon } from "@/components/AppIcon";
import { APP_URL } from "@/lib/seo";

/**
 * Static header for the /[slug] guide pages. The homepage keeps its own
 * scroll-reactive header; these pages don't have a transparent hero to fade
 * from, so this one is rendered solid and needs no client JS.
 */
export function MarketingHeader() {
  return (
    <header className="nav scrolled" id="nav">
      <div className="wrap nav-inner">
        <Link href="/" className="brand">
          <AppIcon className="logo" />
          <span>
            <span className="brand-exam">Exam</span>
            <span className="brand-saver">Saver</span>
          </span>
        </Link>
        <nav className="nav-links">
          <a href="/#features" className="nav-link">Features</a>
          <a href="/#how" className="nav-link">How it works</a>
          <a href="/#faq" className="nav-link">FAQ</a>
        </nav>
        <div className="nav-cta">
          <a href={APP_URL} target="_blank" rel="noopener noreferrer" className="btn btn-mint">
            Open web app
          </a>
        </div>
      </div>
    </header>
  );
}
