from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict


BACKEND_DIR = Path(__file__).resolve().parents[2]


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=BACKEND_DIR / ".env",
        env_file_encoding="utf-8",
    )

    # Supabase
    supabase_url: str
    supabase_service_role_key: str
    supabase_jwt_secret: str          # Project Settings → API → JWT Secret

    # AI keys
    openai_api_key: str
    anthropic_api_key: str = ""

    # App
    app_env: str = "development"
    secret_key: str = "change-me"
    allowed_origins: str = "*"

    # Uploads
    upload_dir: str = "./uploads"
    max_upload_size_mb: int = 50

    # Embeddings
    embedding_model: str = "text-embedding-3-small"
    embedding_dimensions: int = 1536

    # Generation
    generation_model: str = "gpt-4o"
    max_mcq_count: int = 20
    max_flashcard_count: int = 50
    max_fill_blank_count: int = 20

    # Firebase / FCM
    # Path to the Firebase Admin SDK service-account JSON file.
    # Download from: Firebase Console → Project Settings → Service Accounts → Generate new private key
    firebase_credentials_path: str = "./firebase-service-account.json"

    # Flutterwave
    flutterwave_secret_key: str = ""
    flutterwave_public_key: str = ""
    flutterwave_webhook_hash: str = ""         # Set in FLW dashboard → Webhooks → Secret Hash
    flutterwave_base_url: str = "https://api.flutterwave.com/v3"

    # App public URL (used for redirect after payment)
    app_base_url: str = "https://quizify.app"

    @property
    def allowed_origins_list(self) -> list[str]:
        origins = [origin.strip() for origin in self.allowed_origins.split(",") if origin.strip()]
        return origins or ["*"]


settings = Settings()
