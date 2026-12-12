"""Free trials."""
from datetime import date, timedelta

TRIAL_DAYS = 15


def trial_end(start: date) -> date:
    return start + timedelta(days=TRIAL_DAYS)
