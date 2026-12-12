# Ledgerline

Subscription billing for B2B SaaS: plans, seats, invoices, payments, dunning and the customer portal.

- `billing/`: invoices, payments, proration, currency and pricing policies
- `accounts/`: organisations, users, seats, SSO and audit log
- `notifications/`: email templates and webhooks
- `api/`: the HTTP API
- `web/`: the customer portal (TypeScript)
- `docs/`: product and engineering docs

Run the tests with `python3 -m unittest discover -s tests -t .`
