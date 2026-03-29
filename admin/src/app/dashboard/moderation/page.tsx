import { createAdminClient } from "@/lib/supabase/server";
import ModerationTable from "./ModerationTable";

export default async function ModerationPage() {
  const supabase = createAdminClient();

  const { data: materials } = await supabase
    .from("materials")
    .select(
      "id, title, file_name, file_path, status, flagged_reason, created_at, user_id, profiles(display_name, avatar_url)"
    )
    .order("created_at", { ascending: false });

  return <ModerationTable initialMaterials={materials ?? []} />;
}
