-- ============================================================
-- Migration 038: Use server time for challenge started_at
-- ============================================================
-- Previously, started_at was written from the opponent's device clock.
-- If the challenger's device clock was ahead of the opponent's, the
-- challenger computed endAt in the past and saw an immediate 0-0 tie.
--
-- This BEFORE UPDATE trigger overwrites any client-supplied started_at
-- with the DB server's NOW() whenever a session transitions pending → active.
-- Both devices then work from the same authoritative timestamp.
-- ============================================================

CREATE OR REPLACE FUNCTION public.set_challenge_started_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.status = 'active' AND OLD.status = 'pending' THEN
        NEW.started_at = NOW();
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS challenge_auto_started_at ON public.challenge_sessions;

CREATE TRIGGER challenge_auto_started_at
    BEFORE UPDATE ON public.challenge_sessions
    FOR EACH ROW
    EXECUTE FUNCTION public.set_challenge_started_at();
