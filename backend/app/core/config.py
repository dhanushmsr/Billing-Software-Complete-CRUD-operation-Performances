import secrets
from typing import List, Optional
from pydantic_settings import BaseSettings, SettingsConfigDict

# Values that must never be accepted as a production secret (previously committed defaults
# and obvious placeholders). Matching is case-insensitive on the trimmed value.
_FORBIDDEN_SECRET_FRAGMENTS = (
    "dev_secret_key",
    "change_me",
    "changeme",
    "placeholder",
    "sbill_offline_airgap",
    "adminDevSecure".lower(),
)

_DEV_ORIGINS = (
    "http://localhost:3000,http://localhost:5000,http://localhost:8080,"
    "http://127.0.0.1:3000,http://127.0.0.1:8080"
)


class ConfigurationError(RuntimeError):
    """Raised at startup when required production configuration is missing or insecure."""


class Settings(BaseSettings):
    PROJECT_NAME: str = "Universal Billing SaaS Platform"
    ENV: str = "development"
    DEBUG: bool = False
    API_V1_STR: str = "/api/v1"

    # --- Token signing -------------------------------------------------------------
    # No default. In production it must be supplied; in development/test an ephemeral
    # random key is generated per process (tokens do not survive restarts).
    SECRET_KEY: Optional[str] = None
    ACCESS_TOKEN_EXPIRE_MINUTES: int = 30
    ALGORITHM: str = "HS256"
    JWT_ISSUER: str = "universal-billing-api"
    JWT_AUDIENCE: str = "universal-billing-clients"

    # --- CORS: exact origins only, supplied per environment -------------------------
    # Production: must be set explicitly (no wildcard, no *.vercel.app regex).
    ALLOWED_ORIGINS: Optional[str] = None

    # --- Database -------------------------------------------------------------------
    MONGODB_URL: Optional[str] = None
    MONGODB_DB_NAME: str = "universal_billing_saas"

    # --- Payments (no defaults; webhook verification fails closed when unset) -------
    RAZORPAY_KEY_ID: Optional[str] = None
    RAZORPAY_KEY_SECRET: Optional[str] = None
    RAZORPAY_WEBHOOK_SECRET: Optional[str] = None
    # Development/test only: return a local stand-in order instead of calling Razorpay. Refused in production.
    RAZORPAY_MOCK_ORDERS: bool = False

    # --- Offline licensing: Ed25519 (asymmetric). Private key stays server-side. ----
    # Raw 32-byte Ed25519 seed, base64url (no padding). Never ship to clients.
    LICENSE_SIGNING_PRIVATE_KEY: Optional[str] = None
    LICENSE_SIGNING_KEY_ID: str = "lic-key-1"

    # --- Super Admin bootstrap (used ONLY by `python -m app.cli bootstrap-super-admin`)
    # Not read at application startup. Kept here so the CLI can use env-supplied values.
    BOOTSTRAP_SUPER_ADMIN_EMAIL: Optional[str] = None
    BOOTSTRAP_SUPER_ADMIN_PASSWORD: Optional[str] = None

    # --- Sessions / refresh tokens ---------------------------------------------------
    REFRESH_TOKEN_EXPIRE_DAYS: int = 7          # sliding: each rotation issues a fresh 7-day token
    SESSION_ABSOLUTE_DAYS: int = 30             # hard cap from login, regardless of rotation

    # --- MFA -------------------------------------------------------------------------
    MFA_ISSUER: str = "Universal Billing"
    REQUIRE_SUPER_ADMIN_MFA: bool = True        # production refuses to start with False

    # --- Application-level encryption (envelope: AES-256-GCM data keys wrapped by a KEK) --
    # JSON object {"<key id>": "<base64url 32-byte key>"}. Interim keyring held in the secret
    # manager; replace with a KMS-held KEK when one is provisioned. Old ids stay for decryption.
    DATA_KEYRING: Optional[str] = None
    DATA_ACTIVE_KEY_ID: str = "kek-1"
    # Separate key for HMAC blind indexes (exact-match lookups on encrypted fields). base64url, >= 32 bytes.
    DATA_BLIND_INDEX_KEY: Optional[str] = None

    # --- Abuse controls ----------------------------------------------------------------
    RATE_LIMIT_ENABLED: bool = True
    # Number of trusted reverse proxies in front of the app (Render = 1). 0 ignores X-Forwarded-For.
    TRUSTED_PROXY_HOPS: int = 0
    BREACHED_PASSWORD_CHECK: bool = True        # HIBP k-anonymity range lookup; fails open

    # --- Email (password reset codes, security notices). Unset = no email is sent. -------
    SMTP_HOST: Optional[str] = None
    SMTP_PORT: int = 587
    SMTP_USER: Optional[str] = None
    SMTP_PASSWORD: Optional[str] = None
    SMTP_FROM: Optional[str] = None
    PASSWORD_RESET_MINUTES: int = 30

    BACKUP_INTERVAL_HOURS: int = 24   # 0 disables the scheduler
    BACKUP_RETENTION_COUNT: int = 30  # newest manual/scheduled backups kept per business
    SUBSCRIPTION_GRACE_DAYS: int = 7  # after a period ends, full access continues this long before read-only mode

    # --- Login throttling ----------------------------------------------------------
    LOGIN_MAX_FAILED_ATTEMPTS: int = 5
    LOGIN_LOCKOUT_MINUTES: int = 15

    # Demo data: development only, explicit opt-in, password supplied by the developer.
    SEED_DEMO_DATA: bool = False
    DEMO_SEED_PASSWORD: Optional[str] = None

    @property
    def is_production(self) -> bool:
        return self.ENV.strip().lower() == "production"

    @property
    def is_test(self) -> bool:
        return self.ENV.strip().lower() == "test"

    @property
    def effective_secret_key(self) -> str:
        key = (self.SECRET_KEY or "").strip()
        if key:
            return key
        if self.is_production:
            raise ConfigurationError("SECRET_KEY is required in production.")
        return _ephemeral_dev_key()

    @property
    def parsed_allowed_origins(self) -> List[str]:
        raw = (self.ALLOWED_ORIGINS or "").strip()
        if not raw:
            if self.is_production:
                return []  # validate_production_config() refuses to start without origins
            raw = _DEV_ORIGINS
        origins = [o.strip().rstrip("/") for o in raw.split(",") if o.strip()]
        return origins

    def validate_production_config(self) -> None:
        """Fail startup when production configuration is missing or insecure."""
        if not self.is_production:
            return
        problems: List[str] = []

        key = (self.SECRET_KEY or "").strip()
        if len(key.encode("utf-8")) < 32:
            problems.append("SECRET_KEY must be set and at least 32 bytes")
        elif _looks_insecure(key):
            problems.append("SECRET_KEY looks like a placeholder/default value")

        if not (self.MONGODB_URL or "").strip():
            problems.append("MONGODB_URL must be set")

        origins = self.parsed_allowed_origins
        if not origins:
            problems.append("ALLOWED_ORIGINS must list the exact production frontend origins")
        for o in origins:
            if o == "*" or "*" in o:
                problems.append("ALLOWED_ORIGINS must not contain wildcards")
            elif not o.startswith("https://"):
                problems.append(f"ALLOWED_ORIGINS must be HTTPS in production ({o})")

        if not (self.LICENSE_SIGNING_PRIVATE_KEY or "").strip():
            problems.append("LICENSE_SIGNING_PRIVATE_KEY must be set (Ed25519 seed)")

        if self.RAZORPAY_MOCK_ORDERS:
            problems.append("RAZORPAY_MOCK_ORDERS must be false in production")
        if not (self.DATA_BLIND_INDEX_KEY or "").strip():
            problems.append("DATA_BLIND_INDEX_KEY must be set (separate from DATA_KEYRING)")
        if not (self.DATA_KEYRING or "").strip():
            problems.append("DATA_KEYRING must be set (AES-256 key encryption keys)")
        if not self.REQUIRE_SUPER_ADMIN_MFA:
            problems.append("REQUIRE_SUPER_ADMIN_MFA must be true in production")

        if self.ACCESS_TOKEN_EXPIRE_MINUTES > 60:
            problems.append("ACCESS_TOKEN_EXPIRE_MINUTES must be <= 60 in production")

        if problems:
            raise ConfigurationError(
                "Refusing to start with insecure production configuration: " + "; ".join(problems)
            )

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )


_EPHEMERAL: Optional[str] = None


def _ephemeral_dev_key() -> str:
    global _EPHEMERAL
    if _EPHEMERAL is None:
        _EPHEMERAL = secrets.token_urlsafe(48)
    return _EPHEMERAL


def _looks_insecure(value: str) -> bool:
    low = value.strip().lower()
    return any(frag in low for frag in _FORBIDDEN_SECRET_FRAGMENTS)


settings = Settings()
