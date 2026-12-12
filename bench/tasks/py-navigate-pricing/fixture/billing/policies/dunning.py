"""Retrying failed payments."""
RETRY_SCHEDULE_DAYS = (1, 3, 7, 15)
SUSPEND_AFTER_DAYS = 21


def next_retry(failed_attempts: int):
    if failed_attempts >= len(RETRY_SCHEDULE_DAYS):
        return None
    return RETRY_SCHEDULE_DAYS[failed_attempts]
