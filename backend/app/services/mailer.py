"""Outbound email through SMTP (STARTTLS). When SMTP is not configured nothing is sent and a warning is logged."""
import asyncio
import logging
import smtplib
import ssl
from email.message import EmailMessage
from typing import Optional, Protocol

from app.core.config import settings

logger = logging.getLogger("app.mailer")


class Mailer(Protocol):
    async def send(self, to: str, subject: str, body: str) -> bool: ...


class SmtpMailer:
    async def send(self, to: str, subject: str, body: str) -> bool:
        if not (settings.SMTP_HOST and settings.SMTP_FROM):
            logger.warning("SMTP not configured; email '%s' was not sent", subject)
            return False
        msg = EmailMessage()
        msg["From"], msg["To"], msg["Subject"] = settings.SMTP_FROM, to, subject
        msg.set_content(body)

        def _send() -> None:
            with smtplib.SMTP(settings.SMTP_HOST, settings.SMTP_PORT, timeout=10) as s:
                s.starttls(context=ssl.create_default_context())
                if settings.SMTP_USER:
                    s.login(settings.SMTP_USER, settings.SMTP_PASSWORD or "")
                s.send_message(msg)

        try:
            await asyncio.to_thread(_send)
            return True
        except Exception as exc:  # never fail the request because mail failed, never log the body (contains a code)
            logger.error("Email delivery failed: %s", type(exc).__name__)
            return False


_mailer: Mailer = SmtpMailer()


def get_mailer() -> Mailer:
    return _mailer


def set_mailer(m: Mailer) -> None:
    """Test hook / alternative provider."""
    global _mailer
    _mailer = m
