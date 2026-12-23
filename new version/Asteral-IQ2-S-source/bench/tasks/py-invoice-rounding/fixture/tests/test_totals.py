import unittest
from decimal import Decimal

from invoicing import Invoice, Line, total


class TotalsTest(unittest.TestCase):
    def test_simple_invoice(self):
        invoice = Invoice(number="A-1", country="DE", lines=[Line("Seat", Decimal("10.00"), 2)])
        self.assertEqual(total(invoice), Decimal("23.80"))


if __name__ == "__main__":
    unittest.main()
