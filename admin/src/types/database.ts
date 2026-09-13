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
  /**
   * When set, each question carries its own countdown and duration_seconds is
   * derived by the database as question_count * this value. NULL keeps the
   * single whole-quiz budget.
   */
  seconds_per_question: number | null;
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

export interface CompetitionRosterEntry {
  id: string;
  competition_id: string;
  email: string;
  full_name: string | null;
  external_id: string | null;
  user_id: string | null;
  added_by: string | null;
  invited_at: string | null;
  created_at: string;
}

/** One row of get_competition_results — the results table, CSV and live monitor. */
export type ParticipantStatus = "submitted" | "in_progress" | "joined" | "no_show";

export interface CompetitionResultRow {
  user_id: string | null;
  roster_id: string | null;
  display_name: string | null;
  email: string | null;
  external_id: string | null;
  joined_at: string | null;
  started_at: string | null;
  submitted_at: string | null;
  duration_seconds: number | null;
  answered_count: number;
  timed_out_count: number;
  correct_count: number;
  total_questions: number;
  percent: number | null;
  progress_percent: number | null;
  status: ParticipantStatus;
  rank: number | null;
}

/** get_competition_overview — one row. */
export interface CompetitionOverview {
  question_count: number;
  roster_count: number;
  joined_count: number;
  started_count: number;
  submitted_count: number;
  in_progress_count: number;
  no_show_count: number;
  completion_rate: number | null;
  turnout_rate: number | null;
  average_score: number | null;
  average_percent: number | null;
  median_percent: number | null;
  highest_score: number | null;
  lowest_score: number | null;
  pass_count: number;
  pass_rate: number | null;
  average_duration_sec: number | null;
  first_submission_at: string | null;
  last_submission_at: string | null;
}

/** get_competition_question_stats — per-question difficulty. */
export interface CompetitionQuestionStat {
  question_id: string;
  display_order: number;
  question_text: string;
  topic: string | null;
  difficulty: QuestionDifficulty;
  options: string[];
  correct_option: number;
  respondents: number;      // actually answered
  correct_count: number;
  incorrect_count: number;
  timed_out_count: number;  // ran out of time on this question
  skipped_count: number;    // never reached it
  percent_correct: number | null;
  avg_time_ms: number;
  option_counts: number[];
}

export interface ScoreDistributionBucket {
  bucket: number;
  lower_percent: number;
  upper_percent: number;
  label: string;
  participant_count: number;
}

/** Everything the results page renders, in one payload. */
export interface CompetitionAnalytics {
  competition: Competition;
  overview: CompetitionOverview;
  results: CompetitionResultRow[];
  questions: CompetitionQuestionStat[];
  distribution: ScoreDistributionBucket[];
}

/** get_org_competition_overview — the org dashboard roll-up. */
export interface OrgCompetitionCard {
  id: string;
  title: string;
  status: CompetitionStatus;
  starts_at: string | null;
  ends_at: string | null;
  participants?: number;
  submissions?: number;
  roster?: number;
  average_percent?: number | null;
}

export interface OrgCompetitionOverview {
  total_competitions: number;
  draft_count: number;
  published_count: number;
  live_count: number;
  ended_count: number;
  question_count: number;
  roster_count: number;
  total_participants: number;
  unique_participants: number;
  total_submissions: number;
  completion_rate: number | null;
  live: OrgCompetitionCard[];
  upcoming: OrgCompetitionCard[];
  recent: OrgCompetitionCard[];
}

export type CompetitionNotificationKind = "invite" | "starting_soon" | "live" | "results";

export interface CompetitionNotification {
  id: string;
  competition_id: string;
  kind: CompetitionNotificationKind;
  status: "pending" | "sent" | "failed" | "skipped";
  recipient_count: number;
  push_sent: number;
  push_failed: number;
  email_sent: number;
  email_failed: number;
  error: string | null;
  created_at: string;
  sent_at: string | null;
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

// ── Referrals (migration 091) ────────────────────────────────────────────────

/**
 * pending   — attributed at signup, the invited friend hasn't uploaded yet.
 * qualified — they did, but the referrer was over their monthly cap.
 * rewarded  — days granted and written to the ledger.
 * void      — reversed by an admin; the days were clawed back.
 */
export type ReferralStatus = "pending" | "qualified" | "rewarded" | "void";

export interface Referral {
  id: string;
  referrer_id: string;
  referee_id: string;
  referral_code: string;
  status: ReferralStatus;
  qualified_at: string | null;
  rewarded_at: string | null;
  reward_days: number | null;
  void_reason: string | null;
  created_at: string;
  updated_at: string;
}

export interface ReferralStats {
  total: number;
  pending: number;
  qualified: number;
  rewarded: number;
  voided: number;
  last_7_days: number;
  /** Net of clawbacks — void writes a negative ledger row. */
  days_granted: number;
  active_bonuses: number;
}

/** One row of the "who is inviting the most people" leaderboard. */
export interface ReferralLeader {
  referrer_id: string;
  display_name: string;
  email: string | null;
  rewarded_count: number;
  days_earned: number;
}

// ── Weekly campaign eligibility (migration 092) ──────────────────────────────

/**
 * How a user came by the plan they are on. A live plan is not proof of payment:
 * a Flutterwave/Play charge, an admin comp and a 7-day trial all leave an
 * identical-looking row on `profiles`, and referral bonus days (091) grant
 * premium access from outside that table entirely. Prize money makes the
 * distinction worth carrying, so the campaign gate keys off this, not `plan`.
 */
export type CampaignPlanSource = "paid" | "trial" | "comped" | "bonus" | "none";

export type BillingCycle = "weekly" | "monthly" | "yearly";

export interface CampaignEligibleUser {
  user_id: string;
  display_name: string;
  username: string | null;
  email: string | null;
  phone: string | null;
  avatar_url: string | null;
  plan: PlanTier;
  plan_status: PlanStatus;
  plan_source: CampaignPlanSource;
  billing_cycle: BillingCycle;
  current_period_end: string | null;
  streak: number;
  streak_last_date: string | null;
  /** False means the streak is alive but today is still unspent — nudge them. */
  studied_today: boolean;
  /** A freeze is currently holding this streak up, so some days had no study. */
  freeze_active: boolean;
  /** Distinct days with a real study-feature event in the last 7. Advisory: it
   *  is the second opinion on a streak that freezes may have inflated. */
  active_days_7d: number;
  quizzes_7d: number;
  xp: number;
  joined_at: string;
  /** Sitting out after a recent win (migration 102). Excluded from the draw by
   *  default; the export still lists them so the exclusion is visible. */
  in_cooldown: boolean;
  /** First Monday they are eligible again, or null if not sitting out. */
  cooldown_until: string | null;
}

export interface CampaignEligibilityStats {
  eligible: number;
  eligible_at_risk: number;
  paying_subscribers: number;
  /** Of paying_subscribers, how many are on the weekly cycle (migration 095). */
  weekly_subscribers: number;
  upgrade_pool: number;
  almost_pool: number;
  reengage_pool: number;
  trial_pool: number;
  comped_pool: number;
  bonus_pool: number;
}

export type CampaignBucket = "upgrade" | "almost" | "reengage";

export interface CampaignTarget {
  user_id: string;
  display_name: string;
  username: string | null;
  email: string | null;
  phone: string | null;
  avatar_url: string | null;
  plan: PlanTier;
  plan_source: CampaignPlanSource;
  billing_cycle: BillingCycle;
  streak: number;
  streak_last_date: string | null;
  /** Days of studying still needed to qualify. NULL for the reengage bucket,
   *  where the streak has to restart and the answer is the full requirement. */
  days_to_qualify: number | null;
  xp: number;
  joined_at: string;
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
      competition_roster: {
        Row: CompetitionRosterEntry;
        Insert: Partial<CompetitionRosterEntry>;
        Update: Partial<CompetitionRosterEntry>;
      };
      competition_notifications: {
        Row: CompetitionNotification;
        Insert: Partial<CompetitionNotification>;
        Update: Partial<CompetitionNotification>;
      };
      feedback: {
        Row: Feedback;
        Insert: Partial<Feedback>;
        Update: Partial<Feedback>;
      };
      referrals: {
        Row: Referral;
        Insert: Partial<Referral>;
        Update: Partial<Referral>;
      };
    };
    Views: Record<string, never>;
    Functions: Record<string, never>;
    Enums: Record<string, never>;
  };
}
