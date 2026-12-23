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
