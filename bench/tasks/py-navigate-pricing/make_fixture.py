"""Generates fixture/: a ~50-file billing service where the enterprise discount lives in four places,
next to other 15% values (partner discount, annual discount) that must not change. Deterministic."""
import os
import random
import shutil
import textwrap

random.seed(7)
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixture")
shutil.rmtree(ROOT, ignore_errors=True)


def w(path, text):
    full = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(textwrap.dedent(text).lstrip("\n"))


w("pyproject.toml", """
[project]
name = "ledgerline"
version = "4.12.0"
requires-python = ">=3.9"
""")
w("README.md", """
# Ledgerline

Subscription billing for B2B SaaS: plans, seats, invoices, payments, dunning and the customer portal.

- `billing/`: invoices, payments, proration, currency and pricing policies
- `accounts/`: organisations, users, seats, SSO and audit log
- `notifications/`: email templates and webhooks
- `api/`: the HTTP API
- `web/`: the customer portal (TypeScript)
- `docs/`: product and engineering docs

Run the tests with `python3 -m unittest discover -s tests -t .`
""")
w("CHANGELOG.md", """
# Changelog

## 4.12.0
- Seat-based proration for mid-cycle upgrades.
- Dunning retries on days 1, 3, 7 and 15.

## 4.11.0
- Annual plans: 15% off the monthly price.
- Partner programme launch.
""")

# --- billing/policies -------------------------------------------------------------------------------
w("billing/__init__.py", '"""Billing domain."""\n')
w("billing/policies/__init__.py", '"""Pricing and collection policies."""\n')
w("billing/policies/tiers.py", '''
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
''')
w("billing/policies/annual.py", '''
"""Annual billing: pay yearly, save 15% on the monthly price."""
from decimal import Decimal

ANNUAL_DISCOUNT = Decimal("0.15")
MONTHS_PER_YEAR = 12


def annual_price(monthly: Decimal) -> Decimal:
    return (monthly * MONTHS_PER_YEAR * (1 - ANNUAL_DISCOUNT)).quantize(Decimal("0.01"))
''')
w("billing/policies/trials.py", '''
"""Free trials."""
from datetime import date, timedelta

TRIAL_DAYS = 15


def trial_end(start: date) -> date:
    return start + timedelta(days=TRIAL_DAYS)
''')
w("billing/policies/dunning.py", '''
"""Retrying failed payments."""
RETRY_SCHEDULE_DAYS = (1, 3, 7, 15)
SUSPEND_AFTER_DAYS = 21


def next_retry(failed_attempts: int):
    if failed_attempts >= len(RETRY_SCHEDULE_DAYS):
        return None
    return RETRY_SCHEDULE_DAYS[failed_attempts]
''')

# --- billing core ------------------------------------------------------------------------------------
w("billing/invoices.py", '''
"""Invoice assembly."""
from dataclasses import dataclass, field
from decimal import Decimal
from typing import List

from .currency import money
from .policies.tiers import discount_for


@dataclass
class InvoiceLine:
    description: str
    amount: Decimal


@dataclass
class Invoice:
    customer_id: str
    tier: str
    lines: List[InvoiceLine] = field(default_factory=list)

    @property
    def list_total(self) -> Decimal:
        return sum((line.amount for line in self.lines), Decimal("0"))

    @property
    def discount(self) -> Decimal:
        return money(self.list_total * discount_for(self.tier))

    @property
    def total(self) -> Decimal:
        return self.list_total - self.discount
''')
w("billing/currency.py", '''
"""Money helpers."""
from decimal import ROUND_HALF_UP, Decimal

SUPPORTED = ("EUR", "USD", "SEK", "GBP")


def money(value: Decimal) -> Decimal:
    return Decimal(value).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


def check_currency(code: str) -> str:
    if code not in SUPPORTED:
        raise ValueError(f"unsupported currency: {code}")
    return code
''')
w("billing/proration.py", '''
"""Mid-cycle seat changes."""
from decimal import Decimal

from .currency import money


def prorate(monthly_seat_price: Decimal, seats_added: int, days_left: int, days_in_cycle: int = 30) -> Decimal:
    if days_in_cycle <= 0:
        raise ValueError("cycle must have days")
    return money(monthly_seat_price * seats_added * Decimal(days_left) / Decimal(days_in_cycle))
''')
w("billing/payments.py", '''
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
''')

# --- filler modules: accounts, notifications, api ------------------------------------------------------
NOUNS = ["organisation", "user", "seat", "invite", "session", "role", "token", "domain", "webhook", "export"]
VERBS = ["create", "rename", "archive", "restore", "validate", "list", "count", "transfer"]


def filler_module(title, nouns):
    out = [f'"""{title}."""', "from dataclasses import dataclass", "from typing import Dict, List", ""]
    for noun in nouns:
        cls = noun.capitalize()
        out += ["", "@dataclass", f"class {cls}:", "    id: str", "    name: str", f"    active: bool = True", ""]
        store = f"_{noun.upper()}S"
        out += [f"{store}: Dict[str, {cls}] = {{}}", ""]
        for verb in random.sample(VERBS, 4):
            out += [
                "",
                f"def {verb}_{noun}(item_id: str, name: str = \"\") -> {cls}:",
                f'    """{verb.capitalize()} a {noun}."""',
                f"    item = {store}.get(item_id) or {cls}(id=item_id, name=name or item_id)",
                f"    {store}[item_id] = item",
                "    return item",
            ]
        out += ["", f"def all_{noun}s() -> List[{cls}]:", f"    return sorted({store}.values(), key=lambda i: i.name)", ""]
    return "\n".join(out) + "\n"


for pkg, mods in {
    "accounts": ["orgs", "users", "seats", "sso", "audit", "invites"],
    "notifications": ["email", "digest", "webhooks"],
    "api": ["routes", "auth", "ratelimit", "pagination"],
}.items():
    w(f"{pkg}/__init__.py", f'"""{pkg.capitalize()}."""\n')
    for mod in mods:
        w(f"{pkg}/{mod}.py", filler_module(f"{pkg.capitalize()}: {mod}", random.sample(NOUNS, 3)))

w("api/ratelimit.py", '''
"""Per-key API limits."""
REQUESTS_PER_MINUTE = 600
BURST = 15
WINDOW_SECONDS = 60
''')
w("api/serializers.py", '''
"""JSON shapes returned by the API."""
from billing.policies.annual import ANNUAL_DISCOUNT
from billing.policies.tiers import PARTNER_DISCOUNT


def plan_preview(tier: str, monthly: float) -> dict:
    """What the pricing page shows before checkout (percentages are whole numbers)."""
    discounts = {
        "standard": 0,
        "partner": int(PARTNER_DISCOUNT * 100),
        "enterprise": 15,
    }
    return {
        "tier": tier,
        "monthly": monthly,
        "tier_discount_pct": discounts[tier],
        "annual_discount_pct": int(ANNUAL_DISCOUNT * 100),
    }
''')
w("notifications/templates.py", '''
"""Email copy."""
UPGRADE_NUDGE = "Switch to annual billing and save 15% every year."
TRIAL_ENDING = "Your 15-day trial ends in {days} days."
PAYMENT_FAILED = "We couldn't take your payment. We'll retry automatically over the next 15 days."
''')

# --- web ------------------------------------------------------------------------------------------------
w("web/package.json", '{\n  "name": "ledgerline-portal",\n  "private": true,\n  "version": "4.12.0"\n}\n')
w("web/src/pricing/plans.ts", '''
// Prices shown in the customer portal. Discounts are fractions of the list price.
export const ANNUAL_DISCOUNT = 0.15;

export const PLANS = {
  starter: { seatPrice: 9, minSeats: 1, discount: 0 },
  team: { seatPrice: 19, minSeats: 5, discount: 0 },
  partner: { seatPrice: 19, minSeats: 5, discount: 0.15 },
  enterprise: { seatPrice: 39, minSeats: 50, discount: 0.15 },
} as const;

export type PlanId = keyof typeof PLANS;

export function monthlyTotal(plan: PlanId, seats: number): number {
  const p = PLANS[plan];
  return Math.round(p.seatPrice * Math.max(seats, p.minSeats) * (1 - p.discount) * 100) / 100;
}
''')
for name, text in {
    "components/SeatPicker.tsx": "export function SeatPicker({ seats }: { seats: number }) {\n  return <input type=\"number\" min={1} value={seats} />;\n}\n",
    "components/TrialBanner.tsx": "export function TrialBanner() {\n  return <p>Your 15-day trial includes every feature.</p>;\n}\n",
    "components/InvoiceTable.tsx": "export function InvoiceTable({ rows }: { rows: { id: string; total: number }[] }) {\n  return <table>{rows.map((r) => <tr key={r.id}><td>{r.id}</td><td>{r.total}</td></tr>)}</table>;\n}\n",
    "api/client.ts": "export async function get(path: string) {\n  const r = await fetch(`/api${path}`, { signal: AbortSignal.timeout(15000) });\n  return r.json();\n}\n",
}.items():
    w(f"web/src/{name}", text)

# --- docs -------------------------------------------------------------------------------------------------
w("docs/pricing.md", """
# Pricing

| Plan | Price per seat / month | Minimum seats |
| --- | --- | --- |
| Starter | €9 | 1 |
| Team | €19 | 5 |
| Enterprise | €39 | 50 |

## Discounts

- **Annual billing:** 15% off the monthly price, paid yearly.
- **Partners:** members of the partner programme get 15% off list price on Team.
- **Enterprise:** 15% off list price on every invoice, on top of volume pricing negotiated in the contract.

Discounts don't stack except annual billing, which applies after the tier discount.
""")
w("docs/dunning.md", "# Dunning\n\nFailed payments are retried on days 1, 3, 7 and 15. Accounts are suspended after 21 days.\n")
w("docs/architecture.md", "# Architecture\n\nThe API (`api/`) is a thin layer over the billing and accounts domains. The portal (`web/`) talks only to the API.\n")
w("docs/sso.md", "# Single sign-on\n\nEnterprise organisations can enforce SAML SSO. Sessions expire after 15 minutes of inactivity.\n")

# --- tests ------------------------------------------------------------------------------------------------
w("tests/__init__.py", "")
w("tests/test_tiers.py", '''
import unittest
from decimal import Decimal

from billing.policies.tiers import discount_for


class TiersTest(unittest.TestCase):
    def test_discounts(self):
        self.assertEqual(discount_for("standard"), Decimal("0"))
        self.assertEqual(discount_for("partner"), Decimal("0.15"))
        self.assertEqual(discount_for("enterprise"), Decimal("0.15"))

    def test_unknown(self):
        with self.assertRaises(ValueError):
            discount_for("gold")
''')
w("tests/test_invoices.py", '''
import unittest
from decimal import Decimal

from billing.invoices import Invoice, InvoiceLine
from billing.policies.annual import annual_price


class InvoiceTest(unittest.TestCase):
    def test_standard_has_no_discount(self):
        inv = Invoice("c1", "standard", [InvoiceLine("Seats", Decimal("100.00"))])
        self.assertEqual(inv.total, Decimal("100.00"))

    def test_annual(self):
        self.assertEqual(annual_price(Decimal("10.00")), Decimal("102.00"))
''')
w("tests/test_proration.py", '''
import unittest
from decimal import Decimal

from billing.proration import prorate


class ProrationTest(unittest.TestCase):
    def test_half_cycle(self):
        self.assertEqual(prorate(Decimal("30.00"), 2, 15), Decimal("30.00"))
''')
w("scripts/seed.py", '''
"""Creates demo data for local development."""
from accounts.orgs import *  # noqa: F401,F403

DEMO_ORGS = ["Northwind", "Contoso", "Fabrikam"]
''')
print(sum(len(f) for _, _, f in os.walk(ROOT)), "files")
