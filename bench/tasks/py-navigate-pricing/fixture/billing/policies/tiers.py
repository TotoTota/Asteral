"""Customer tiers and their list-price discounts."""
from decimal import Decimal

STANDARD_DISCOUNT = Decimal("0")
PARTNER_DISCOUNT = Decimal("0.15")
ENTERPRISE_DISCOUNT = Decimal("0.15")

TIER_DISCOUNTS = {
    "standard": STANDARD_DISCOUNT,
    "partner": PARTNER_DISCOUNT,
    "enterprise": ENTERPRISE_DISCOUNT,
}


def discount_for(tier: str) -> Decimal:
    try:
        return TIER_DISCOUNTS[tier]
    except KeyError:
        raise ValueError(f"unknown tier: {tier}") from None
