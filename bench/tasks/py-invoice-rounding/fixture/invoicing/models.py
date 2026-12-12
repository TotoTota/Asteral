from dataclasses import dataclass, field
from decimal import Decimal
from typing import List


@dataclass
class Line:
    description: str
    unit_price: Decimal
    quantity: int = 1


@dataclass
class Invoice:
    number: str
    country: str
    tier: str = "standard"
    lines: List[Line] = field(default_factory=list)
