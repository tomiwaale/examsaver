export type UserRole = "user" | "admin";
export type MaterialStatus = "processing" | "ready" | "error" | "flagged";
export type StudySetType = "mcq" | "flashcard" | "fill_blank" | "summary";

export type PlanTier = "free" | "standard" | "premium";
export type PlanStatus = "active" | "trialing" | "past_due" | "cancelled" | "expired";

export type OrgType =
  | "university_association"
  | "department"
  | "faculty"
  | "secondary_school"
  | "tutorial_center"
  | "other";

export type OrgStatus = "active" | "suspended" | "archived" | "pending" | "rejected";
export type OrgMemberRole = "owner" | "editor" | "viewer";

export interface Organization {
  id: string;
  slug: string;
  name: string;
  type: OrgType;
  affiliated_institution: string | null;
  contact_person: string | null;
  description: string | null;
  logo_url: string | null;
  contact_email: string;
  status: OrgStatus;
  created_by: string | null;
  created_at: string;
  updated_at: string;
}

export type CompetitionStatus = "draft" | "published" | "live" | "ended" | "cancelled";
export type CompetitionVisibility = "public" | "invite_only";
export type QuestionDifficulty = "easy" | "medium" | "hard";

export interface Competition {
  id: string;
  org_id: string;
  title: string;
  description: string | null;
  banner_url: string | null;
  starts_at: string | null;
  ends_at: string | null;
  duration_seconds: number;
  visibility: CompetitionVisibility;
  invite_code: string | null;
  eligibility_email_domain: string | null;
  max_participants: number | null;
  randomize_questions: boolean;
  randomize_options: boolean;
  show_explanations: boolean;
  status: CompetitionStatus;
  published_at: string | null;
  created_by: string | null;
  created_at: string;
  updated_at: string;
  // from competition_summary view
  question_count?: number;
}

export interface CompetitionQuestion {
  id: string;
  competition_id: string;
  question_text: string;
  options: string[];          // always 4 items
  correct_option: number;     // 0-3
  explanation: string | null;
  topic: string | null;
  difficulty: QuestionDifficulty;
  display_order: number;
  created_at: string;
}

// An AI-generated question awaiting review — same shape as a CompetitionQuestion
// before it has been persisted (no id/competition_id/created_at/display_order yet).
export type QuestionDraft = Omit<CompetitionQuestion, "id" | "competition_id" | "created_at" | "display_order">;

export interface OrganizationMember {
  id: string;
  org_id: string;
  user_id: string;
  role: OrgMemberRole;
  invited_by: string | null;
  invited_at: string;
  accepted_at: string | null;
  // joined fields
  profiles?: Pick<Profile, "display_name" | "avatar_url" | "email"> | null;
  organizations?: Pick<Organization, "id" | "name" | "slug"> | null;
}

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
  phone?: string | null;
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

export type FeedbackCategory = "bug" | "annoying" | "love" | "wish" | "general";
export type FeedbackStatus = "new" | "in_progress" | "resolved" | "wont_fix";

export interface Feedback {
  id: string;
  /** NULL once the submitter deletes their account — the snapshots below stay. */
  user_id: string | null;
  user_email: string | null;
  user_display_name: string | null;
  category: FeedbackCategory;
  message: string;
  contact_email: string | null;
  app_version: string | null;
  platform: string | null;
  screen: string | null;
  plan_at_submit: string | null;
  status: FeedbackStatus;
  admin_note: string | null;
  handled_by: string | null;
  handled_at: string | null;
  metadata: Record<string, unknown>;
  created_at: string;
  updated_at: string;
}

export interface FeedbackStats {
  total: number;
  new_count: number;
  in_progress: number;
  resolved: number;
  wont_fix: number;
  last_7_days: number;
  bugs_open: number;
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
      organizations: {
        Row: Organization;
        Insert: Partial<Organization>;
        Update: Partial<Organization>;
      };
      organization_members: {
        Row: OrganizationMember;
        Insert: Partial<OrganizationMember>;
        Update: Partial<OrganizationMember>;
      };
      competitions: {
        Row: Competition;
        Insert: Partial<Competition>;
        Update: Partial<Competition>;
      };
      competition_questions: {
        Row: CompetitionQuestion;
        Insert: Partial<CompetitionQuestion>;
        Update: Partial<CompetitionQuestion>;
      };
      feedback: {
        Row: Feedback;
        Insert: Partial<Feedback>;
        Update: Partial<Feedback>;
      };
    };
    Views: Record<string, never>;
    Functions: Record<string, never>;
    Enums: Record<string, never>;
  };
}
