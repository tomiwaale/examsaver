import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.8";

import { getSupabaseConfig } from "./env.ts";

export type SupabaseClient = ReturnType<typeof createClient>;

export function getServiceClient(): SupabaseClient {
  const { url, serviceRoleKey } = getSupabaseConfig();
  return createClient(url, serviceRoleKey, {
    auth: {
      autoRefreshToken: false,
      persistSession: false,
    },
  });
}

function bearerTokenFrom(request: Request): string | null {
  const authHeader = request.headers.get("authorization") || "";
  const [scheme, token] = authHeader.split(" ");
  if (scheme?.toLowerCase() !== "bearer" || !token) {
    return null;
  }
  return token;
}

export async function requireAdminUser(request: Request) {
  const token = bearerTokenFrom(request);
  if (!token) {
    throw new Error("Missing bearer token");
  }

  const supabase = getServiceClient();
  const { data: authData, error: authError } = await supabase.auth.getUser(token);
  if (authError || !authData.user) {
    throw new Error("Could not verify caller");
  }

  const { data: profile, error: profileError } = await supabase
    .from("profiles")
    .select("id, role, is_banned")
    .eq("id", authData.user.id)
    .single();

  if (profileError || !profile) {
    throw new Error("Could not load caller profile");
  }

  if (profile.is_banned) {
    throw new Error("Banned users cannot send notifications");
  }

  if (profile.role !== "admin") {
    throw new Error("Admin access required");
  }

  return authData.user;
}
