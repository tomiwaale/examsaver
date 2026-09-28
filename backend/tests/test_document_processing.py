"""Document processing surviving a database that times out.

Both production failures behind this came after extraction had already
succeeded: the write that stores the text timed out — once as an httpx
ReadTimeout with an empty message, once as Postgres 57014 — and the document
was lost. The error path could then fail the same way, leaving the material on
"processing" with no push to say otherwise.
"""
import unittest
from types import SimpleNamespace
from unittest.mock import patch

import httpx

from app.api.routes import documents
from app.core import supabase_client as sc


def _statement_timeout():
    return Exception(
        "{'message': 'canceling statement due to statement timeout', 'code': '57014', "
        "'hint': None, 'details': None}"
    )


class _FakeQuery:
    def __init__(self, client, table, payload):
        self._client, self._table, self._payload = client, table, payload

    def eq(self, *_args):
        return self

    async def execute(self):
        if self._table == "materials" and self._client.failures:
            raise self._client.failures.pop(0)
        self._client.updates.append((self._table, self._payload))
        return SimpleNamespace(data=[])


class _FakeTable:
    def __init__(self, client, name):
        self._client, self._name = client, name

    def update(self, payload):
        return _FakeQuery(self._client, self._name, payload)


class _FakeRpc:
    async def execute(self):
        return SimpleNamespace(data=None)


class _FakeSupabase:
    """Fails the next `materials` writes with the given errors, in order."""

    def __init__(self, failures=()):
        self.failures = list(failures)
        self.updates = []

    def table(self, name):
        return _FakeTable(self, name)

    def rpc(self, *_args):
        return _FakeRpc()

    def statuses(self):
        return [p.get("status") for t, p in self.updates if t == "materials" and "status" in p]


class ProcessDocumentTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.ready_pushes = []
        self.failed_pushes = []

        async def extract_text(*_a, **_k):
            return "The loop of Henle concentrates urine. " * 20

        async def embed_chunks(*_a, **_k):
            return None

        async def notify_ready(**kwargs):
            self.ready_pushes.append(kwargs)

        async def notify_failed(**kwargs):
            self.failed_pushes.append(kwargs)

        async def no_sleep(_seconds):
            return None

        for patcher in [
            patch.object(documents, "extract_text", extract_text),
            patch.object(documents, "embed_chunks", embed_chunks),
            patch.object(documents, "notify_material_ready", notify_ready),
            patch.object(documents, "notify_material_failed", notify_failed),
            patch.object(documents.settings, "delete_original_after_processing", False),
            patch.object(sc.asyncio, "sleep", no_sleep),
        ]:
            patcher.start()
            self.addCleanup(patcher.stop)

    async def _run(self, sb):
        async def get_supabase():
            return sb

        with patch.object(documents, "get_supabase", get_supabase):
            await documents._process_document(
                "/tmp/notes.pdf", "u/notes.pdf", "mat-1", "application/pdf",
                user_id="user-1", title="Renal",
            )

    async def test_an_empty_read_timeout_on_the_text_save_is_retried(self):
        sb = _FakeSupabase(failures=[httpx.ReadTimeout("")])

        await self._run(sb)

        self.assertEqual(sb.statuses(), ["embedding", "ready"])
        self.assertEqual(len(self.ready_pushes), 1)
        self.assertEqual(self.failed_pushes, [])

    async def test_a_statement_timeout_on_the_text_save_is_retried(self):
        sb = _FakeSupabase(failures=[_statement_timeout()])

        await self._run(sb)

        self.assertEqual(sb.statuses(), ["embedding", "ready"])

    async def test_the_user_is_told_when_the_database_stays_down(self):
        # Every write fails: the three text-save attempts and all three
        # attempts to mark the material failed.
        sb = _FakeSupabase(failures=[_statement_timeout()] * (2 * sc._MAX_DB_ATTEMPTS))

        await self._run(sb)  # must not raise out of the background task

        self.assertEqual(sb.statuses(), [])
        self.assertEqual(len(self.failed_pushes), 1, "the failure push must still go out")
        self.assertNotIn("57014", self.failed_pushes[0]["reason"])

    async def test_a_failure_marks_the_material_with_a_readable_reason(self):
        sb = _FakeSupabase(failures=[_statement_timeout()] * sc._MAX_DB_ATTEMPTS)

        await self._run(sb)

        self.assertEqual(sb.statuses(), ["error"])
        reason = sb.updates[-1][1]["error_message"]
        self.assertIn("upload it again", reason)
        self.assertNotIn("57014", reason)


class FriendlyErrorTests(unittest.TestCase):
    def test_timeouts_on_our_side_read_as_try_again(self):
        for exc in (httpx.ReadTimeout(""), _statement_timeout()):
            self.assertIn("upload it again", documents._friendly_processing_error(exc))

    def test_a_problem_with_the_file_keeps_its_own_message(self):
        exc = ValueError("Old-format .ppt files are not supported.")
        self.assertEqual(
            documents._friendly_processing_error(exc),
            "Old-format .ppt files are not supported.",
        )


class TransientErrorTests(unittest.TestCase):
    def test_http_timeouts_count_as_transient_even_without_a_message(self):
        self.assertTrue(sc._is_transient_db_error(httpx.ReadTimeout("")))
        self.assertTrue(sc._is_transient_db_error(httpx.RemoteProtocolError("")))


if __name__ == "__main__":
    unittest.main()
