import type { MetadataRoute } from "next";
import { SITE_URL } from "@/lib/seo";

/**
 * Served at /robots.txt.
 *
 * This host runs both the public marketing site and the admin dashboard, so the
 * disallow list is what keeps the private half out of the index and stops
 * crawlers burning budget on routes that always redirect to /login.
 */
export default function robots(): MetadataRoute.Robots {
  return {
    rules: [
      {
        userAgent: "*",
        allow: "/",
        /*
         * Only the routes that are never publicly linked are blocked here.
         * /login, /register, /room/*, /delete-account and friends are left
         * crawlable on purpose and carry a `noindex` meta tag instead — a
         * robots.txt disallow would stop Google fetching the page, and it can
         * only honour a noindex it is allowed to read.
         */
        disallow: ["/api/", "/dashboard"],
      },
    ],
    sitemap: `${SITE_URL}/sitemap.xml`,
    host: SITE_URL,
  };
}
