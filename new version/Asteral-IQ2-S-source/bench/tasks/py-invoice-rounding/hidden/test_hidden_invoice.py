import unittest
from decimal import ROUND_HALF_UP, Decimal as D

from invoicing import Invoice, Line, breakdown, discount, subtotal, tax, total

RATES = {"FI": D("0.255"), "SE": D("0.25"), "DE": D("0.19")}
TIERS = {"standard": D("0"), "partner": D("0.10"), "enterprise": D("0.15")}
CASES = [
    ([("19.99", 3)], "FI", "enterprise"),
    ([("0.10", 3), ("0.20", 1)], "SE", "standard"),
    ([("1234.56", 7), ("0.01", 1)], "DE", "partner"),
    ([("2.675", 2)], "FI", "partner"),
    ([("99.95", 1), ("5.05", 3)], "FI", "enterprise"),
    ([("0.333", 3)], "SE", "enterprise"),
]


def cents(x):
    return x.quantize(D("0.01"), rounding=ROUND_HALF_UP)


def expected(lines, country, tier):
    sub = sum((D(p) * q for p, q in lines), D("0"))
    disc = cents(sub * TIERS[tier])
    net = sub - disc
    tx = cents(net * RATES[country])
    return sub, disc, net, tx, net + tx


def make(lines, country, tier):
    return Invoice(number="T", country=country, tier=tier, lines=[Line("x", D(p), q) for p, q in lines])


class HiddenInvoiceTest(unittest.TestCase):
    def test_breakdown_matches_rules(self):
        for lines, country, tier in CASES:
            with self.subTest(lines=lines, country=country, tier=tier):
                b = breakdown(make(lines, country, tier))
                self.assertEqual((b["subtotal"], b["discount"], b["net"], b["tax"], b["total"]), expected(lines, country, tier))
                for value in b.values():
                    self.assertIsInstance(value, D)

    def test_functions_match_breakdown(self):
        for lines, country, tier in CASES:
            with self.subTest(lines=lines, country=country, tier=tier):
                inv = make(lines, country, tier)
                sub, disc, _, tx, tot = expected(lines, country, tier)
                self.assertEqual((subtotal(inv), discount(inv), tax(inv), total(inv)), (sub, disc, tx, tot))

    def test_unknown_values(self):
        with self.assertRaisesRegex(ValueError, "NO"):
            total(make([("1", 1)], "NO", "standard"))
        with self.assertRaisesRegex(ValueError, "gold"):
            total(make([("1", 1)], "FI", "gold"))


if __name__ == "__main__":
    unittest.main()
