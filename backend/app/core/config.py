from typing import Optional
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    PROJECT_NAME: str = "Universal Billing SaaS Platform"
    ENV: str = "development"
    DEBUG: bool = True
    API_V1_STR: str = "/api/v1"

    # Security: 256-bit cryptographic secret key
    SECRET_KEY: str = "56ec94523343e9926d32d5dbb0c98974f8aeb35d3aacbf84b66624f9d589413f"
    ACCESS_TOKEN_EXPIRE_MINUTES: int = 1440  # 24 hours
    ALGORITHM: str = "HS256"

    @property
    def effective_secret_key(self) -> str:
        if not self.SECRET_KEY or not str(self.SECRET_KEY).strip():
            return "56ec94523343e9926d32d5dbb0c98974f8aeb35d3aacbf84b66624f9d589413f"
        return str(self.SECRET_KEY).strip()

    # MongoDB Atlas (default points directly to cluster)
    MONGODB_URL: str = "mongodb+srv://dhanushm2k4_db_user:JS7TFTFckYaZGqCm@builling.g98xemt.mongodb.net/?retryWrites=true&w=majority"
    MONGODB_DB_NAME: str = "universal_billing_saas"

    # Payment Gateway - Razorpay
    RAZORPAY_KEY_ID: str = "rzp_test_placeholder_key"
    RAZORPAY_KEY_SECRET: str = "placeholder_secret_never_commit"
    RAZORPAY_WEBHOOK_SECRET: str = "placeholder_webhook_secret"

    # Offline Standalone One-Time Activation Master Secret
    LICENSE_MASTER_SECRET: str = "SBILL_OFFLINE_AIRGAP_MASTER_KEY_2026_SECURE"

    # Super Admin Bootstrap (created if none exists)
    SUPER_ADMIN_EMAIL: str = "dhanush@universalbilling.io"
    SUPER_ADMIN_PASSWORD: str = "123"

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )


settings = Settings()
