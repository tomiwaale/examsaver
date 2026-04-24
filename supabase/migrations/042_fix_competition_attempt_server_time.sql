-- ============================================================
-- Migration 042: Force server time for competition attempt started_at
-- ============================================================
-- competition_attempts.started_at already has DEFAULT NOW(), which
-- fires when the client omits the field. But a client that sends an
-- explicit started_at value (e.g. a date in the future) could extend
-- their quiz timer.
--
-- This BEFORE INSERT trigger overwrites any client-supplied started_at
-- with the DB server's NOW() so the timer is always anchored to the
-- server clock, regardless of what the client sends.
-- ============================================================

CREATE OR REPLACE FUNCTION public.set_competition_attempt_started_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.started_at = NOW();
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS competition_attempt_server_time ON public.competition_attempts;

CREATE TRIGGER competition_attempt_server_time
    BEFORE INSERT ON public.competition_attempts
    FOR EACH ROW
    EXECUTE FUNCTION public.set_competition_attempt_started_at();
