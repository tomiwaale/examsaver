-- ============================================================
-- Migration 008: Update chat message limits per plan
-- Free: 3 prompts, Standard: 6 prompts, Premium: unlimited
-- Run in Supabase SQL Editor after 007_subscriptions.sql
-- ============================================================

UPDATE public.subscription_plans
SET chat_messages_per_day = 3
WHERE id = 'free';

UPDATE public.subscription_plans
SET chat_messages_per_day = 6
WHERE id = 'standard';

-- Premium stays -1 (unlimited)
