"""Payment attempts against the processor."""
from dataclasses import dataclass

from .policies.dunning import next_retry


@dataclass
class PaymentAttempt:
    invoice_id: str
    succeeded: bool
    failure_code: str = ""


def schedule_after_failure(attempts: list):
    failures = sum(1 for a in attempts if not a.succeeded)
    return next_retry(failures)
