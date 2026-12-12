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
