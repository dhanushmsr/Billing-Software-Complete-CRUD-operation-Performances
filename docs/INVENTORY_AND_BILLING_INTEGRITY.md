# Inventory, Invoice Numbering, Idempotency and Payment Integrity (Phase C)

## Invoice creation order (each step atomic; earlier steps are undone on failure)
1. Idempotency replay (`tenant_id + idempotency_key`).
2. Authorization: branch (must exist in the tenant, and be one the user may act in), price/tax vs catalog, discounts.
3. Server-side totals (integer minor units).
4. Stock reservation: conditional `$inc` with `stock_quantity >= qty` (no oversell). Any failed line returns the lines already taken.
5. Invoice number from an atomic counter (`counters`, per tenant per month), seeded from existing invoices on first use.
6. Invoice insert. A **unique partial index** on `(tenant_id, idempotency_key)` makes concurrent duplicates collapse to one invoice; the loser releases its stock and returns the winner's invoice.
7. Immutable `stock_movements` with `idempotency_ref` (unique partial index) so the same logical movement is recorded once.

## Returns, voids, edits
- Return/void **claim** the invoice atomically (`ISSUED -> RETURNED|VOIDED`); anything else is refused, so duplicate or concurrent calls cannot restore stock twice, and void-after-return / return-after-void is impossible.
- Stock restored = the **net amount previously deducted** for that invoice (from its movements), so it is correct after edits and after the tenant changes tracking mode. DISABLED tracking never creates stock.
- Edits: permission by state (unpaid: `billing:edit_draft`/`billing:create`; paid: `billing:edit_finalized` + grace period), branch check, optimistic concurrency (409 on a concurrent change), stock deltas reserved atomically and rolled back if the edit fails.

## Authorization rules added
| Rule | Permission |
|---|---|
| Price or tax different from catalog, or a line with no catalog product | `billing:override_price` (owners always) |
| Any discount (line or cash) | `billing:apply_discount` (owners always) |
| Invoice branch | must exist in tenant and be in the user's `branch_ids` (empty list = unrestricted, legacy behaviour) |
| Edit unpaid invoice | was: any signed-in user; now `billing:edit_draft` or `billing:create` |
Behaviour change for default **Cashier** accounts: they can bill catalog items at catalog price only; discounts and ad-hoc items now need an explicit grant.

## Payments
- Order creation: invoice must be `ISSUED` and unpaid, amount must equal the balance, currency must equal the business currency, real Razorpay Orders API call (mock orders only with `RAZORPAY_MOCK_ORDERS`, refused in production), 503 if credentials missing.
- Verify: signature + order must belong to the caller's tenant; settlement is an atomic claim, idempotent, and refuses voided/returned/already-paid/underpaid invoices (flagged `NEEDS_REVIEW` + audited).
- Webhook: 503 without a secret (fails closed), non-ASCII signatures no longer crash, event claimed *before* processing and released (`FAILED`) if processing throws so the gateway's retry works; tenant derived from our payment record, amount and currency must equal the order; every outcome is audited.

## Residual risks (not eliminated)
- **Crash window:** stock reservation, invoice insert and movement insert are separate writes. A process crash between them can leave stock decremented without an invoice/movement (or an invoice without its movement). MongoDB multi-document transactions on Atlas would close this; not implemented. A reconciliation job comparing `products.stock_quantity` with the sum of movements is the interim control (not built).
- **Concurrency tests run on an in-memory mock** that serializes operations. They prove the logic and the unique-index/claim design, not behaviour under true parallel load on Atlas. Run a load test against a real cluster before relying on this.
- **Client idempotency key:** the Flutter client generates a new key for every submit, so a user-level retry after a network failure is not de-duplicated. The key must be generated once per cart.
- The partial-payment/credit-sale model, customer balances, refunds against payments, and payment-method reports are **not** implemented; `PAID` now requires full payment, otherwise use `PENDING`.
- Audit logs are still ordinary writable collections (no hash chain, no central writer); not done.
- Backups (encrypted, verified restore) are not done.
