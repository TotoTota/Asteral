import unittest
from decimal import Decimal

from billing.proration import prorate


class ProrationTest(unittest.TestCase):
    def test_half_cycle(self):
        self.assertEqual(prorate(Decimal("30.00"), 2, 15), Decimal("30.00"))
