import type { Metadata } from "next";
import { noindexMetadata } from "@/lib/seo";

/**
 * The login page is a client component, so its noindex has to be declared on a
 * layout. Crawling stays allowed in robots.txt on purpose — a blocked URL can
 * still be indexed from an inbound link, and Google has to be able to fetch the
 * page to see the noindex.
 */
export const metadata: Metadata = noindexMetadata("Sign in");

export default function AuthLayout({ children }: { children: React.ReactNode }) {
  return <>{children}</>;
}
