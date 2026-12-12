"""Invoice amounts. See README.md for the rules."""
from decimal import ROUND_HALF_UP, Decimal

from .models import Invoice

TAX_RATES = {"FI": Decimal("0.255"), "SE": Decimal("0.25"), "DE": Decimal("0.19")}
DISCOUNTS = {"standard": Decimal("0"), "partner": Decimal("0.10"), "enterprise": Decimal("0.15")}
CENT = Decimal("0.01")


def _cents(value: Decimal) -> Decimal:
    return value.quantize(CENT, rounding=ROUND_HALF_UP)


def _rate(table: dict, key: str, what: str) -> Decimal:
    if key not in table:
        raise ValueError(f"unknown {what}: {key}")
    return table[key]


def subtotal(invoice: Invoice) -> Decimal:
    return sum((Decimal(line.unit_price) * line.quantity for line in invoice.lines), Decimal("0"))


def discount(invoice: Invoice) -> Decimal:
    return _cents(subtotal(invoice) * _rate(DISCOUNTS, invoice.tier, "tier"))


def net(invoice: Invoice) -> Decimal:
    return subtotal(invoice) - discount(invoice)


def tax(invoice: Invoice) -> Decimal:
    return _cents(net(invoice) * _rate(TAX_RATES, invoice.country, "country"))


def total(invoice: Invoice) -> Decimal:
    return net(invoice) + tax(invoice)


def breakdown(invoice: Invoice) -> dict:
    return {"subtotal": subtotal(invoice), "discount": discount(invoice), "net": net(invoice),
            "tax": tax(invoice), "total": total(invoice)}
