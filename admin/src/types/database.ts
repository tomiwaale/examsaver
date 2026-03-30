export type UserRole = "user" | "admin";
export type MaterialStatus = "processing" | "ready" | "error" | "flagged";
export type StudySetType = "mcq" | "flashcard" | "fill_blank" | "summary";

export type PlanTier = "free" | "standard" | "premium";
export type PlanStatus = "active" | "trialing" | "past_due" | "cancelled" | "expired";

export interface Profile {
  id: string;
  display_name: string;
  avatar_url: string | null;
  role: UserRole;
  is_banned: boolean;
  ban_reason: string | null;
  streak: number;
  created_at: string;
  updated_at: string;
  // billing
  plan: PlanTier;
  plan_status: PlanStatus;
  current_period_end: string | null;
  email?: string; // joined from auth.users
}

export interface Material {
  id: string;
  user_id: string;
  title: string;
  file_name: string;
  file_path: string | null;
  status: MaterialStatus;
  flagged_reason: string | null;
  created_at: string;
  profiles?: Pick<Profile, "display_name" | "avatar_url"> | null;
}

export interface AiLog {
  id: string;
  user_id: string;
  material_id: string | null;
  action_type: "mcq" | "flashcard" | "fill_blank" | "summary" | "chat" | "embed";
  tokens_used: number;
  model: string;
  cost_usd: number;
  duration_ms: number;
  error: string | null;
  created_at: string;
  profiles?: Pick<Profile, "display_name"> | null;
}

export interface Database {
  public: {
    Tables: {
      profiles: {
        Row: Profile;
        Insert: Partial<Profile>;
        Update: Partial<Profile>;
      };
      materials: {
        Row: Material;
        Insert: Partial<Material>;
        Update: Partial<Material>;
      };
      ai_logs: {
        Row: AiLog;
        Insert: Partial<AiLog>;
        Update: Partial<AiLog>;
      };
    };
    Views: Record<string, never>;
    Functions: Record<string, never>;
    Enums: Record<string, never>;
  };
}
