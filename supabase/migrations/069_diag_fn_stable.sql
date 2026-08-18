-- Migration 069: admin_pipeline_diag() only reads state — declare it STABLE
-- (correct volatility, and lets PostgREST expose it to GET for read-only use).

ALTER FUNCTION public.admin_pipeline_diag() STABLE;
