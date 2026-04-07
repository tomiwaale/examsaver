import os
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from fastapi import HTTPException

from app.api.dependencies import AuthUser
from app.api.routes import billing
from app.core.config import Settings
from app.services import flutterwave as flw


class _FakeProfilesQuery:
    def select(self, *_args, **_kwargs):
        return self

    def eq(self, *_args, **_kwargs):
        return self

    def single(self):
        return self

    async def execute(self):
        return SimpleNamespace(
            data={
                "display_name": "Test User",
                "email": "test@example.com",
            }
        )


class _FakeSupabaseClient:
    def table(self, _name: str):
        return _FakeProfilesQuery()


class BillingTests(unittest.IsolatedAsyncioTestCase):
    async def test_checkout_maps_flutterwave_auth_failure_to_bad_gateway(self):
        async def fake_acreate_client(*_args, **_kwargs):
            return _FakeSupabaseClient()

        async def fake_create_payment_link(**_kwargs):
            raise flw.FlutterwaveAPIError(
                "Billing provider authentication failed. Check FLUTTERWAVE_SECRET_KEY in backend/.env.",
                status_code=401,
            )

        with patch.object(billing, "acreate_client", fake_acreate_client):
            with patch.object(billing.flw, "create_payment_link", fake_create_payment_link):
                with self.assertRaises(HTTPException) as ctx:
                    await billing.create_checkout(
                        billing.CheckoutRequest(
                            plan="premium",
                            billing_cycle="monthly",
                            currency="NGN",
                        ),
                        AuthUser(id="user-12345678", email="test@example.com"),
                    )

        self.assertEqual(ctx.exception.status_code, 502)
        self.assertIn("Billing provider authentication failed", ctx.exception.detail)


class SettingsTests(unittest.TestCase):
    def test_settings_load_from_backend_env_even_outside_backend_cwd(self):
        repo_root = Path(__file__).resolve().parents[2]
        expected_env_path = repo_root / "backend" / ".env"

        self.assertEqual(Path(Settings.model_config["env_file"]).resolve(), expected_env_path.resolve())

        original_cwd = Path.cwd()
        try:
            os.chdir(repo_root)
            fresh_settings = Settings()
        finally:
            os.chdir(original_cwd)

        self.assertEqual(fresh_settings.app_env, "development")
        self.assertEqual(fresh_settings.allowed_origins, "*")
        self.assertEqual(fresh_settings.allowed_origins_list, ["*"])

    def test_settings_normalize_legacy_embedding_model_names(self):
        legacy_settings = Settings(embedding_model="text-embedding-004")
        prefixed_legacy_settings = Settings(embedding_model="models/text-embedding-004")
        prefixed_supported_settings = Settings(embedding_model="models/gemini-embedding-001")

        self.assertEqual(legacy_settings.embedding_model, "gemini-embedding-001")
        self.assertEqual(prefixed_legacy_settings.embedding_model, "gemini-embedding-001")
        self.assertEqual(prefixed_supported_settings.embedding_model, "gemini-embedding-001")


if __name__ == "__main__":
    unittest.main()
