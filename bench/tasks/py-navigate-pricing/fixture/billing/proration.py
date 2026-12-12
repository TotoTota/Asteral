"""Mid-cycle seat changes."""
from decimal import Decimal

from .currency import money


def prorate(monthly_seat_price: Decimal, seats_added: int, days_left: int, days_in_cycle: int = 30) -> Decimal:
    if days_in_cycle <= 0:
        raise ValueError("cycle must have days")
    return money(monthly_seat_price * seats_added * Decimal(days_left) / Decimal(days_in_cycle))
