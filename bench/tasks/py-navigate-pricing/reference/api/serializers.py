"""JSON shapes returned by the API."""
from billing.policies.annual import ANNUAL_DISCOUNT
from billing.policies.tiers import ENTERPRISE_DISCOUNT, PARTNER_DISCOUNT


def plan_preview(tier: str, monthly: float) -> dict:
    """What the pricing page shows before checkout (percentages are whole numbers)."""
    discounts = {
        "standard": 0,
        "partner": int(PARTNER_DISCOUNT * 100),
        "enterprise": int(ENTERPRISE_DISCOUNT * 100),
    }
    return {
        "tier": tier,
        "monthly": monthly,
        "tier_discount_pct": discounts[tier],
        "annual_discount_pct": int(ANNUAL_DISCOUNT * 100),
    }
