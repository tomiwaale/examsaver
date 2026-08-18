import { type NextRequest } from "next/server";
import { updateSession } from "@/lib/supabase/middleware";

export async function middleware(request: NextRequest) {
  return await updateSession(request);
}

export const config = {
  /*
   * Narrowed to the only two routes the middleware actually acts on: it gates
   * /dashboard behind a session and bounces signed-in admins away from /login.
   *
   * Previously this matched every request, so each hit on the marketing pages
   * paid for a Supabase `getUser()` round trip at the edge before anything was
   * served. Those pages have no session to refresh, and the added latency was
   * showing up in TTFB for both crawlers and users.
   */
  matcher: ["/dashboard/:path*", "/login"],
};
