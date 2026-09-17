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
        # Two files, in precedence order: `.env` holds the shared/committed-
        # shape config, `.env.local` overrides it with whatever this machine
        # needs. Later files win, so a key in .env.local beats the same key in
        # .env. Both are gitignored.
        #
        # Real environment variables still beat both, which is what keeps
        # Railway authoritative in production — nothing here is read there.
        env_file=(BACKEND_DIR / ".env", BACKEND_DIR / ".env.local"),
        env_file_encoding="utf-8",
        extra="ignore",
    )

    # Supabase
    supabase_url: str
    supabase_service_role_key: str
    supabase_jwt_secret: str = ""     # Optional when using Supabase's server-side token lookup

    # AI keys
    gemini_api_key: str                 # Required — used for generation, chat, and embeddings
    openai_api_key: str = ""            # Unused — kept for backwards compatibility
    anthropic_api_key: str = ""

    # Transcription (recorded notes: lectures, ward rounds, tutorials)
    #
    # Optional by design: with no key set, `transcription_provider` falls back
    # to Gemini's transcribe_media_file, so a deploy that is missing the secret
    # produces worse transcripts rather than a dead feature. Follows the
    # ocr_provider precedent below for selecting an implementation by string.
    deepgram_api_key: str = ""
    transcription_provider: str = "deepgram"   # deepgram | gemini
    # nova-3-medical is the reason to use Deepgram at all: it is trained on
    # clinical speech, and generic ASR turns "Augmentin 625 BD" into nonsense.
    # That holds for a pharmacology lecture as much as for a ward round — the
    # audience is the same, only the room changes. Kept in config so
    # nova-3-general can be A/B'd without a deploy.
    deepgram_model: str = "nova-3-medical"
    deepgram_timeout_seconds: int = 900
    # Comma-separated Deepgram redaction classes. Deliberately NOT "numbers":
    # that strips every numeric token, including drug doses and lab values.
    # See the note in services/transcription/deepgram.py.
    deepgram_redact: str = "pci"
    deepgram_callback_token: str = ""          # mirrors the Play webhook token
    note_max_upload_mb: int = 60
    note_max_duration_seconds: int = 10800     # 3 h
    note_part_max_mb: int = 5
    # A monthly cap bounds the total spend but not the rate; this stops a
    # recorder left running from costing a fortune overnight.
    note_max_seconds_per_day: int = 10800      # 3 h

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

    generation_model: str = "gemini-2.5-flash-lite"
    generation_fallback_models: str = "gemini-3.6-flash,gemini-flash-lite-latest,gemini-flash-latest"
    mcq_model: str = "gemini-2.5-flash-lite"
    chat_model: str = "gemini-2.5-flash-lite"

    # Clinical case scenarios. The patient and the classifier are boxed in by
    # the leak check and a closed enum, so a weaker model degrades gracefully
    # there; the consultant is the only surface where quality is PERCEIVED
    # rather than enforced, and it is a handful of calls against the patient's
    # dozens, so it gets the tier up.
    case_patient_model: str = "gemini-2.5-flash-lite"
    case_classifier_model: str = "gemini-2.5-flash-lite"
    case_consultant_model: str = "gemini-2.5-flash"
    case_judge_model: str = "gemini-2.5-flash"

    # ── Voice, for clinical cases ────────────────────────────────────────
    #
    # LiveKit Cloud carries the audio. Hand-rolling a Deepgram websocket would
    # give us a transcript and nothing else — no VAD, no turn-taking, no
    # barge-in, no reconnection. On a Nigerian mobile network the transport
    # resilience is worth more than the transcript.
    livekit_url: str = ""
    livekit_api_key: str = ""
    livekit_api_secret: str = ""

    # The worker registers under this name and rooms dispatch it explicitly, so
    # it never joins a room that is not a case session.
    livekit_agent_name: str = "examsaver-patient"

    # nova-3-medical is trained on clinical speech, which is the whole reason
    # Deepgram is already in this codebase (see transcription/deepgram.py).
    # Keyterm prompting is documented for Nova-3; whether it applies to the
    # medical variant is UNVERIFIED and needs a real test with Nigerian
    # speakers before the case library fills.
    case_stt_model: str = "nova-3-medical"
    # Aura-1, not Aura-2: half the rate, and most of the patient's speech is
    # pre-generated at publish time anyway.
    case_tts_model: str = "aura-asteria-en"
    case_tts_model_male: str = "aura-orion-en"
    # The consultant is a third voice, distinct from either patient. A student
    # must never be unsure whether the person speaking is the patient they are
    # clerking or the examiner marking them.
    case_tts_model_consultant: str = "aura-arcas-en"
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
    # Weekly payment plans must be created in the Flutterwave dashboard with a
    # weekly interval before weekly checkout can auto-renew; without these the
    # charge still succeeds but no payment_plan is attached, so it bills once
    # and never renews.
    flw_plan_standard_weekly_ngn: str = ""
    flw_plan_standard_weekly_usd: str = ""
    flw_plan_premium_weekly_ngn: str = ""
    flw_plan_premium_weekly_usd: str = ""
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
        return self._model_chain(self.generation_model)

    @property
    def mcq_model_chain(self) -> list[str]:
        """MCQ model, then the general generation model, then its fallbacks."""
        return self._model_chain(self.mcq_model, self.generation_model)

    @property
    def chat_model_chain(self) -> list[str]:
        """Chat model, then general generation model, then its fallbacks."""
        return self._model_chain(self.chat_model, self.generation_model)

    @property
    def case_patient_model_chain(self) -> list[str]:
        """Patient renderer, then the chat model, then the usual fallbacks."""
        return self._model_chain(self.case_patient_model, self.chat_model)

    @property
    def case_classifier_model_chain(self) -> list[str]:
        """Utterance classifier — constrained output, so cheap is fine."""
        return self._model_chain(self.case_classifier_model, self.generation_model)

    @property
    def case_consultant_model_chain(self) -> list[str]:
        """The viva. One tier up: this is the surface students judge."""
        return self._model_chain(self.case_consultant_model, self.chat_model)

    @property
    def case_judge_model_chain(self) -> list[str]:
        """Accept/reject against doctor-written phrasings. One call, so accuracy
        is worth more than the saving."""
        return self._model_chain(self.case_judge_model, self.generation_model)

    def _model_chain(self, *primaries: str) -> list[str]:
        chain: list[str] = []
        for model in (*primaries, *self.generation_fallback_models.split(",")):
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
