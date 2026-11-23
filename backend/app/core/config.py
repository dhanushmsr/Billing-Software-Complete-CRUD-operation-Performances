import os
from typing import List, Optional
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    PROJECT_NAME: str = "Universal Billing SaaS Platform"
    ENV: str = "development"
    DEBUG: bool = True
    API_V1_STR: str = "/api/v1"

    # Security: 256-bit cryptographic secret key (>= 32 chars)
    SECRET_KEY: str = "dev_secret_key_universal_billing_platform_minimum_32_bytes"
    ACCESS_TOKEN_EXPIRE_MINUTES: int = 1440  # 24 hours
    ALGORITHM: str = "HS256"

    # CORS configuration
    ALLOWED_ORIGINS: str = (
        "http://localhost:3000,http://localhost:5000,http://localhost:8080,"
        "http://127.0.0.1:3000,http://127.0.0.1:8080,"
        "https://billing-software-complete-crud-oper.vercel.app,"
        "https://billing-software-complete-crud-operation.vercel.app"
    )

    # MongoDB Atlas Database URI (configured via MONGODB_URL in production)
    MONGODB_URL: str = "mongodb://localhost:27017"
    MONGODB_DB_NAME: str = "universal_billing_saas"

    # Payment Gateway - Razorpay
    RAZORPAY_KEY_ID: str = "rzp_test_placeholder_key"
    RAZORPAY_KEY_SECRET: str = "placeholder_secret_never_commit"
    RAZORPAY_WEBHOOK_SECRET: str = "placeholder_webhook_secret"

    # Offline Standalone One-Time Activation Master Secret
    LICENSE_MASTER_SECRET: str = "SBILL_OFFLINE_AIRGAP_MASTER_KEY_2026_SECURE"

    # Super Admin Bootstrap (created if none exists)
    SUPER_ADMIN_EMAIL: str = "admin@universalbilling.io"
    SUPER_ADMIN_PASSWORD: str = "AdminDevSecure#2026"

    @property
    def effective_secret_key(self) -> str:
        key = str(self.SECRET_KEY).strip() if self.SECRET_KEY else ""
        if len(key.encode("utf-8")) < 32:
            if self.is_production:
                raise ValueError("SECRET_KEY must be at least 32 characters (256 bits) in production!")
            # In development/test, ensure at least 32 bytes to satisfy RFC 7518
            return (key + "_dev_key_padded_to_at_least_32_bytes_sha256")[:64]
        return key

    @property
    def is_production(self) -> bool:
        return self.ENV.strip().lower() == "production"

    @property
    def parsed_allowed_origins(self) -> List[str]:
        raw = self.ALLOWED_ORIGINS or ""
        origins = [o.strip() for o in raw.split(",") if o.strip()]
        # Always guarantee Vercel production and staging domains are recognized
        guaranteed = [
            "https://billing-software-complete-crud-oper.vercel.app",
            "https://billing-software-complete-crud-operation.vercel.app",
        ]
        for g in guaranteed:
            if g not in origins and "*" not in origins:
                origins.append(g)
        return origins if origins else ["*"]

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )


settings = Settings()
