from pathlib import Path
from typing import Any

from pydantic import field_validator, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


BACKEND_DIR = Path(__file__).resolve().parents[2]
_LEGACY_EMBEDDING_MODEL_ALIASES = {
    "text-embedding-004": "gemini-embedding-001",
}


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=BACKEND_DIR / ".env",
        env_file_encoding="utf-8",
    )

    # Supabase
    supabase_url: str
    supabase_service_role_key: str
    supabase_jwt_secret: str = ""     # Optional when using Supabase's server-side token lookup

    # AI keys
    gemini_api_key: str                 # Required — used for generation, chat, and embeddings
    openai_api_key: str = ""            # Unused — kept for backwards compatibility
    anthropic_api_key: str = ""

    # App
    app_env: str = "development"
    secret_key: str = "change-me"
    allowed_origins: str = "*"

    # Uploads
    upload_dir: str = "./uploads"
    max_upload_size_mb: int = 50
    ocr_provider: str = "doctr"  # doctr | paddle | tesseract
    ocr_language: str = "en"
    ocr_timeout_seconds: int = 15
    ocr_tesseract_timeout_seconds: int = 25
    ocr_paddle_init_timeout_seconds: int = 60
    ocr_paddle_detection_model_name: str = "PP-OCRv5_mobile_det"
    ocr_paddle_recognition_model_name: str = "en_PP-OCRv5_mobile_rec"
    ocr_paddle_cpu_threads: int = 4
    ocr_paddle_det_limit_side_len: int = 960
    ocr_doctr_model: str = "db_resnet50"  # doctr model name (db_resnet50, db_mobilenet_v3_large, etc.)
    ocr_doctr_recognition_model: str = "crnn_vgg16_bn"
    delete_original_after_processing: bool = False
    graceful_no_embedding_mode: bool = True

    # Embeddings
    embedding_model: str = "gemini-embedding-001"
    embedding_dimensions: int = 768

    # Generation
    generation_model: str = "gemini-2.5-flash-lite"
    # Comma-separated models to fall back to when the primary generation model
    # is overloaded (503 UNAVAILABLE) or rate-limited. Tried in order after the
    # first retry — a different model sits on a different capacity pool, so
    # rotating recovers far more often than retrying the same one.
    generation_fallback_models: str = "gemini-flash-latest,gemini-2.0-flash"
    # Chat needs stronger reasoning over retrieved context than bulk generation,
    # so it defaults to the full flash tier via Google's rolling alias rather
    # than a pinned version — pinned versions (e.g. gemini-2.5-flash) can get
    # cut off from new API keys/projects with a 404 while still listed as
    # available. Override with CHAT_MODEL env var.
    chat_model: str = "gemini-flash-latest"
    max_mcq_count: int = 20
    max_flashcard_count: int = 50
    max_fill_blank_count: int = 20

    # Firebase / FCM
    # Option A (cloud/Railway): set FIREBASE_CREDENTIALS_JSON to the full service-account JSON string.
    # Option B (local): set FIREBASE_CREDENTIALS_PATH to the file path.
    firebase_credentials_json: str = ""
    firebase_credentials_path: str = "./firebase-service-account.json"

    # Flutterwave
    flutterwave_secret_key: str = ""
    flutterwave_public_key: str = ""
    flutterwave_webhook_hash: str = ""         # Set in FLW dashboard → Webhooks → Secret Hash
    flutterwave_base_url: str = "https://api.flutterwave.com/v3"

    # Flutterwave Payment Plan IDs — create each plan on the FLW dashboard under
    # Subscriptions → Payment Plans, then paste the integer plan IDs here.
    # Nigeria pays in NGN; everyone else pays in USD.
    # If a plan ID is blank the first payment still works but won't auto-renew.
    flw_plan_standard_monthly_ngn: str = ""
    flw_plan_standard_monthly_usd: str = ""
    flw_plan_standard_yearly_ngn: str = ""
    flw_plan_standard_yearly_usd: str = ""
    flw_plan_premium_monthly_ngn: str = ""
    flw_plan_premium_monthly_usd: str = ""
    flw_plan_premium_yearly_ngn: str = ""
    flw_plan_premium_yearly_usd: str = ""

    # Google Play Billing
    # Option A (cloud/Railway): set GOOGLE_PLAY_SERVICE_ACCOUNT_JSON to the full JSON string.
    # Option B (local): set GOOGLE_PLAY_SERVICE_ACCOUNT_PATH to the file path.
    google_play_service_account_json: str = ""
    google_play_service_account_path: str = "./google-play-service-account.json"
    google_play_package_name: str = "com.example.quizify"  # Update before publishing
    # Secret token appended to the Pub/Sub push URL so only Google can call the webhook.
    # Set the same value in Cloud Pub/Sub → push subscription URL → ?token=VALUE
    google_play_webhook_token: str = ""

    # App public URL (used for redirect after payment)
    app_base_url: str = "https://app.examsaverapp.com"

    @field_validator("embedding_model", mode="before")
    @classmethod
    def normalize_embedding_model(cls, value: Any) -> Any:
        if not isinstance(value, str):
            return value
        return _normalize_embedding_model(value)

    @model_validator(mode="after")
    def validate_required_settings(self) -> "Settings":
        invalid_fields: list[str] = []

        for field_name in (
            "supabase_url",
            "supabase_service_role_key",
            "gemini_api_key",
        ):
            value = getattr(self, field_name, "")
            if _is_placeholder(value):
                invalid_fields.append(field_name)

        if invalid_fields:
            missing = ", ".join(invalid_fields)
            raise ValueError(
                "Missing required backend configuration. "
                "Set real values for: "
                f"{missing} in backend/.env or the process environment."
            )

        return self

    @property
    def allowed_origins_list(self) -> list[str]:
        origins = [origin.strip() for origin in self.allowed_origins.split(",") if origin.strip()]
        return origins or ["*"]

    @property
    def generation_model_chain(self) -> list[str]:
        """Primary generation model followed by its de-duplicated fallbacks."""
        chain = [self.generation_model.strip()]
        for model in self.generation_fallback_models.split(","):
            model = model.strip()
            if model and model not in chain:
                chain.append(model)
        return chain


def _is_placeholder(value: str) -> bool:
    stripped = value.strip()
    if not stripped:
        return True

    placeholder_prefixes = (
        "https://YOUR_PROJECT",
        "YOUR_",
        "sk-...",
        "your-very-secret",
    )
    return any(stripped.startswith(prefix) for prefix in placeholder_prefixes)


def _normalize_embedding_model(value: str) -> str:
    normalized = value.strip().strip('"').strip("'")
    if normalized.lower().startswith("models/"):
        normalized = normalized.split("/", 1)[1]

    return _LEGACY_EMBEDDING_MODEL_ALIASES.get(normalized.lower(), normalized)


settings = Settings()
