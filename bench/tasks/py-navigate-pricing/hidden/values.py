"""Checks the four places that define or show the enterprise discount, and the distractors."""
import re
import sys
from decimal import Decimal

failures = []


def expect(ok, what):
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failures.append(what)


from billing.policies import tiers  # noqa: E402
from api.serializers import plan_preview  # noqa: E402

expect(tiers.ENTERPRISE_DISCOUNT == Decimal("0.12"), "backend: ENTERPRISE_DISCOUNT is 0.12")
expect(tiers.PARTNER_DISCOUNT == Decimal("0.15"), "backend: partner discount still 0.15")
expect(plan_preview("enterprise", 39)["tier_discount_pct"] == 12, "API: enterprise preview shows 12")
expect(plan_preview("partner", 19)["tier_discount_pct"] == 15, "API: partner preview still 15")
expect(plan_preview("enterprise", 39)["annual_discount_pct"] == 15, "API: annual discount still 15")

ts = open("web/src/pricing/plans.ts").read()
ent = re.search(r"enterprise:\s*\{[^}]*discount:\s*([0-9.]+)", ts)
par = re.search(r"partner:\s*\{[^}]*discount:\s*([0-9.]+)", ts)
expect(bool(ent) and float(ent.group(1)) == 0.12, "web: enterprise discount is 0.12")
expect(bool(par) and float(par.group(1)) == 0.15, "web: partner discount still 0.15")
expect("ANNUAL_DISCOUNT = 0.15" in ts, "web: annual discount still 0.15")

doc = open("docs/pricing.md").read()
lines = {k: next((l for l in doc.splitlines() if l.startswith(f"- **{k}")), "") for k in ("Enterprise", "Partners", "Annual")}
expect("12%" in lines["Enterprise"] and "15%" not in lines["Enterprise"], "docs: Enterprise line says 12%")
expect("15%" in lines["Partners"] and "15%" in lines["Annual"], "docs: partner and annual lines still say 15%")
sys.exit(1 if failures else 0)
