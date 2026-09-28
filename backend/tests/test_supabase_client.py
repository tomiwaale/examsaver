"""Shared Supabase clients and transient-write retry.

Covers the fix for the 57014 statement timeouts: one connection pool per
process instead of one per call, and a completed generation surviving a
one-off database blip instead of 500ing after the tokens are already spent.
"""
import asyncio
import threading
import unittest
from unittest.mock import patch

from app.core import supabase_client as sc


def _timeout_error():
    return Exception(
        "{'message': 'canceling statement due to statement timeout', 'code': '57014'}"
    )


class WithDbRetryTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        # No real sleeping — these tests assert on attempts, not wall clock.
        patcher = patch.object(sc.asyncio, "sleep", new=_noop_sleep)
        patcher.start()
        self.addCleanup(patcher.stop)

    async def test_returns_result_without_retrying_when_the_write_lands(self):
        calls = []

        async def op():
            calls.append(1)
            return "saved"

        self.assertEqual(await sc.with_db_retry(op), "saved")
        self.assertEqual(len(calls), 1)

    async def test_statement_timeout_is_retried_and_can_succeed(self):
        calls = []

        async def op():
            calls.append(1)
            if len(calls) == 1:
                raise _timeout_error()
            return "saved"

        self.assertEqual(await sc.with_db_retry(op), "saved")
        self.assertEqual(len(calls), 2, "should have retried exactly once")

    async def test_gives_up_after_the_attempt_ceiling_and_reraises(self):
        calls = []

        async def op():
            calls.append(1)
            raise _timeout_error()

        with self.assertRaises(Exception) as ctx:
            await sc.with_db_retry(op)

        self.assertIn("57014", str(ctx.exception))
        self.assertEqual(len(calls), sc._MAX_DB_ATTEMPTS)

    async def test_a_real_error_is_raised_immediately_not_retried(self):
        """A constraint violation is the caller's bug — retrying only hides it."""
        calls = []

        async def op():
            calls.append(1)
            raise ValueError("violates check constraint study_sets_difficulty_check")

        with self.assertRaises(ValueError):
            await sc.with_db_retry(op)
        self.assertEqual(len(calls), 1, "must not retry a deterministic failure")

    async def test_dropped_connection_counts_as_transient(self):
        calls = []

        async def op():
            calls.append(1)
            if len(calls) == 1:
                raise Exception("server closed the connection unexpectedly")
            return "saved"

        self.assertEqual(await sc.with_db_retry(op), "saved")
        self.assertEqual(len(calls), 2)


async def _noop_sleep(_seconds):
    return None


class SharedClientTests(unittest.IsolatedAsyncioTestCase):
    """One pool per process — the whole point of the fix."""

    def setUp(self):
        self._reset()

    def tearDown(self):
        self._reset()

    @staticmethod
    def _reset():
        sc._async_client = None
        sc._async_client_loop = None
        sc._async_lock = None
        sc._sync_client = None

    async def test_concurrent_callers_share_a_single_async_client(self):
        built = []

        async def fake_acreate_client(*_a, **_k):
            built.append(1)
            await asyncio.sleep(0)  # yield, so a racing caller can interleave
            return object()

        with patch("supabase.acreate_client", fake_acreate_client):
            clients = await asyncio.gather(*(sc.get_supabase() for _ in range(10)))

        self.assertEqual(len(built), 1, "the lock must collapse the race to one build")
        self.assertEqual(len({id(c) for c in clients}), 1, "all callers get one client")

    async def test_the_async_client_is_cached_across_separate_calls(self):
        with patch("supabase.acreate_client", _one_shot_async()):
            first = await sc.get_supabase()
            second = await sc.get_supabase()
        self.assertIs(first, second)

    def test_concurrent_threads_share_a_single_sync_client(self):
        built = []

        def fake_create_client(*_a, **_k):
            built.append(1)
            return object()

        seen = []
        with patch("supabase.create_client", fake_create_client):
            threads = [
                threading.Thread(target=lambda: seen.append(sc.get_supabase_sync()))
                for _ in range(10)
            ]
            for t in threads:
                t.start()
            for t in threads:
                t.join()

        self.assertEqual(len(built), 1)
        self.assertEqual(len({id(c) for c in seen}), 1)


def _one_shot_async():
    async def fake(*_a, **_k):
        return object()
    return fake


if __name__ == "__main__":
    unittest.main()
