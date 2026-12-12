"""Invoice amounts. See README.md for the rules."""
from .models import Invoice

TAX_RATES = {"FI": 0.255, "SE": 0.25, "DE": 0.19}
DISCOUNTS = {"standard": 0.0, "partner": 0.10, "enterprise": 0.15}


def subtotal(invoice: Invoice):
    return sum(float(line.unit_price) * line.quantity for line in invoice.lines)


def discount(invoice: Invoice):
    return subtotal(invoice) * DISCOUNTS[invoice.tier]


def tax(invoice: Invoice):
    return subtotal(invoice) * TAX_RATES[invoice.country]


def total(invoice: Invoice):
    return round(subtotal(invoice) - discount(invoice) + tax(invoice), 2)


def breakdown(invoice: Invoice) -> dict:
    return {
        "subtotal": subtotal(invoice),
        "discount": discount(invoice),
        "net": subtotal(invoice) - discount(invoice),
        "tax": tax(invoice),
        "total": total(invoice),
    }
