# invoicing

Computes invoice amounts for the billing service.

## Rules (signed off by finance)

All amounts are `decimal.Decimal`. Never use floats.

1. Line amount = unit price × quantity (exact).
2. **Subtotal** = sum of line amounts.
3. **Discount** = subtotal × the tier's rate, rounded half-up to cents.
4. **Net** = subtotal − discount.
5. **Tax** = net × the country's VAT rate, rounded half-up to cents. Tax is charged on the discounted amount.
6. **Total** = net + tax.

Tier rates: standard 0%, partner 10%, enterprise 15%.
VAT rates: FI 25.5%, SE 25%, DE 19%.

An unknown country or tier raises `ValueError` whose message names the unknown value.

## API

`subtotal(invoice)`, `discount(invoice)`, `tax(invoice)`, `total(invoice)` and `breakdown(invoice)`
(a dict with the keys `subtotal`, `discount`, `net`, `tax`, `total`).
