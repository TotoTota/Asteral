"""Money helpers."""
from decimal import ROUND_HALF_UP, Decimal

SUPPORTED = ("EUR", "USD", "SEK", "GBP")


def money(value: Decimal) -> Decimal:
    return Decimal(value).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


def check_currency(code: str) -> str:
    if code not in SUPPORTED:
        raise ValueError(f"unsupported currency: {code}")
    return code
