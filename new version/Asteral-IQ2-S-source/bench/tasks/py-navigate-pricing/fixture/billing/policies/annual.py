"""Annual billing: pay yearly, save 15% on the monthly price."""
from decimal import Decimal

ANNUAL_DISCOUNT = Decimal("0.15")
MONTHS_PER_YEAR = 12


def annual_price(monthly: Decimal) -> Decimal:
    return (monthly * MONTHS_PER_YEAR * (1 - ANNUAL_DISCOUNT)).quantize(Decimal("0.01"))
