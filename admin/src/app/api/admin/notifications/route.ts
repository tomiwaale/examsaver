import { NextRequest, NextResponse } from "next/server";
import { createAdminClient, createServerSupabaseClient } from "@/lib/supabase/server";

const VALID_PLATFORMS = ["android", "ios", "web"] as const;

type Platform = (typeof VALID_PLATFORMS)[number];

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

export async function POST(req: NextRequest) {
  try {
    const serverClient = await createServerSupabaseClient();
    const {
      data: { user },
    } = await serverClient.auth.getUser();

    if (!user) {
      return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
    }

    const {
      data: { session },
    } = await serverClient.auth.getSession();

    if (!session?.access_token) {
      return NextResponse.json({ error: "Missing active session" }, { status: 401 });
    }

    const adminClient = createAdminClient() as any;
    const { data: callerProfile } = await adminClient
      .from("profiles")
      .select("role")
      .eq("id", user.id)
      .single();

    if (callerProfile?.role !== "admin") {
      return NextResponse.json({ error: "Admin access required" }, { status: 403 });
    }

    const body = await req.json().catch(() => ({}));

    const title = typeof body.title === "string" ? body.title.trim() : "";
    const messageBody = typeof body.body === "string" ? body.body.trim() : "";

    if (!title || !messageBody) {
      return NextResponse.json(
        { error: "`title` and `body` are required" },
        { status: 400 }
      );
    }

    const platforms = Array.isArray(body.platforms)
      ? Array.from(
          new Set(
            body.platforms.filter(
              (value: unknown): value is Platform => VALID_PLATFORMS.includes(value as Platform)
            )
          )
        )
      : [];

    const targetUserIds = Array.isArray(body.user_ids)
      ? Array.from(
          new Set(
            body.user_ids.filter(
              (value: unknown): value is string =>
                typeof value === "string" && value.trim().length > 0
            )
          )
        )
      : undefined;

    const customData = body.data;
    if (customData !== undefined && !isRecord(customData)) {
      return NextResponse.json(
        { error: "`data` must be a JSON object when provided" },
        { status: 400 }
      );
    }

    const parsedLimit = Number(body.limit ?? 1000);
    const limit = Number.isFinite(parsedLimit)
      ? Math.min(5000, Math.max(1, Math.trunc(parsedLimit)))
      : 1000;

    const edgeFunctionUrl = `${process.env.NEXT_PUBLIC_SUPABASE_URL}/functions/v1/admin-push-notification`;

    const response = await fetch(edgeFunctionUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${session.access_token}`,
        apikey: process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
      },
      body: JSON.stringify({
        title,
        body: messageBody,
        route: typeof body.route === "string" ? body.route.trim() || "home" : "home",
        image_url: typeof body.image_url === "string" ? body.image_url.trim() || undefined : undefined,
        data: customData,
        limit,
        dry_run: Boolean(body.dry_run),
        respect_preferences: body.respect_preferences !== false,
        platforms,
        user_ids: targetUserIds,
      }),
      cache: "no-store",
    });

    const payload = await response.json().catch(() => ({ error: "Invalid response from notification service" }));

    return NextResponse.json(payload, { status: response.status });
  } catch (error) {
    console.error("Admin notification request failed:", error);
    return NextResponse.json({ error: "Internal server error" }, { status: 500 });
  }
}
