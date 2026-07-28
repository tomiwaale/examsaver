export interface PeriodStat {
  period: string;
  questions: number;
  flashcards: number;
  summaries: number;
  calls: number;
  tokens: number;
  cost_usd: number;
  errors: number;
}

export interface BucketPoint {
  bucket: string;
  questions: number;
  flashcards: number;
  summaries: number;
  calls: number;
  tokens: number;
  cost_usd: number;
}

export interface BankStat {
  total_questions: number;
  shared_questions: number;
  distinct_topics: number;
  distinct_subjects: number;
  contributors: number;
  total_served: number;
  added_today: number;
  added_week: number;
}

export interface TypeStat {
  action_type: string;
  items: number;
  calls: number;
  tokens: number;
  cost_usd: number;
  avg_ms: number;
}
