from typing import Optional
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    PROJECT_NAME: str = "Universal Billing SaaS Platform"
    ENV: str = "development"
    DEBUG: bool = True
    API_V1_STR: str = "/api/v1"

    # Security: Secrets must be loaded via environment variables in production
    SECRET_KEY: str = "CHANGE_ME_IN_PRODUCTION_SUPER_SECRET_KEY_MIN_32_BYTES"
    ACCESS_TOKEN_EXPIRE_MINUTES: int = 1440  # 24 hours
    ALGORITHM: str = "HS256"

    # MongoDB Atlas
    MONGODB_URL: str = "mongodb://localhost:27017"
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
