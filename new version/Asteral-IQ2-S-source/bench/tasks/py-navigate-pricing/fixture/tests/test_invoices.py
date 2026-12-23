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
