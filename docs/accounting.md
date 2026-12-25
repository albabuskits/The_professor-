# Accounting model

The ledger is a strict double-entry system implemented in PostgreSQL. The Dart
`accounting_engine` mirrors the same rules for offline previews and tests, but
**the database is the single source of truth**: every posted journal is created
by a `SECURITY DEFINER` function inside the same transaction as the business
document it belongs to.

## 1. Chart of accounts

`public.chart_of_accounts` uses a `system_key` for well-known accounts so that
posting logic never depends on user-editable names or codes. Business types
(sole trader / company / partnership) seed accounts from `app.chart_templates`
via `app.seed_chart_of_accounts()` during registration.

Groups (`account_groups`) provide the balance-sheet / P&L grouping. A group
account (`is_group = true`) cannot be posted to directly (trigger + function
check). Accounts carry a normal balance (`debit` for assets/expenses, `credit`
for liabilities/equity/revenue), currency, and optional `parent_id`.

## 2. Journal entries

* `journal_entries` has `total_debit = total_credit` as a CHECK constraint and a
  trigger that validates every line at insert (`debit >= 0`, `credit >= 0`,
  exactly one of debit/credit positive, at least two lines, all accounts in the
  same tenant and active).
* Entry numbering `JE-000001` is per tenant, allocated inside the transaction
  with `app.next_document_number()` using a row lock on `document_sequences`.
* `source_type` / `source_id` record the originating document so every balance
  can be traced back (`sales_invoice`, `sales_invoice_cogs`, `sales_return`,
  `purchase_invoice`, `customer_payment`, `supplier_payment`, `expense`,
  `account_transfer`, `cash_closing`, `bank_reconciliation`,
  `inventory_adjustment`, `inventory_count`, `manual`, `reversal`).
* **Immutability**: once `status = 'posted'`, `UPDATE`/`DELETE` on the entry or
  its lines raises `55000 lines of posted journal entries are immutable` /
  `posted journal entries cannot be deleted`, except the controlled reversal
  path (`app.reverse_journal_entry_internal`) which checks the period is open
  and writes a mirrored entry linked via `reversal_of_id`.
* Posting into a closed `accounting_periods` row raises `55000`. A period can be
  reopened only with a reason; both actions are audited.

## 3. Money and quantities

* PostgreSQL: `numeric(19,4)`. Function inputs with more than 4 decimal places
  are rejected (`22023`) so Dart fixed-point values (BigInt scaled by 10,000)
  and the DB agree exactly.
* Rounding: tax is `round(net * rate / 100, 4)` per line, half away from zero
  (PostgreSQL `round(numeric)`); Dart `Rate.applyTo` implements the same rule.
* Inventory valuation: moving weighted average cost per (warehouse, product)
  stored in `inventory_items.avg_cost`; COGS is `round(qty * avg_cost, 4)`.
  Negative stock is refused (`23514`) when the tenant setting
  `inventory.allow_negative_stock` is false (default).

## 4. Posting templates (the business rules)

| Event | Debit | Credit |
|-------|-------|--------|
| Sales invoice confirmed | A/R (customer total), Discounts given (discount) | Revenue (net of discount), VAT payable (tax) |
| Sales invoice COGS | Cost of goods sold (qty × avg cost) | Inventory (per warehouse) |
| Sales return | Revenue (net), VAT payable (tax) | A/R (total returned) |
| Sales return COGS | Inventory (returned qty × avg cost) | Cost of goods sold |
| Customer payment | Cash/Bank account | A/R |
| Purchase invoice | Inventory (subtotal), VAT receivable (tax) | A/P (supplier total) |
| Supplier payment | A/P | Cash/Bank |
| Expense | Expense account | Cash/Bank |
| Account transfer | To account | From account |
| Cash closing difference | Cash (shortage) or Cash over/short (overage) | Cash over/short or Cash |
| Inventory adjustment shortage | Inventory adjustment expense | Inventory |
| Inventory adjustment overage | Inventory | Inventory adjustment expense |
| Inventory count shortage / overage | Same as adjustment | Same as adjustment |
| Stock transfer between warehouses | No ledger entry (quantity only) | — |

Returns reduce the original invoice's `returned_amount` and `balance_due`;
status transitions are `draft → confirmed → partially_paid/paid` (+ `overdue`
derived and stored by a scheduled/daily check), and returns add `partially_returned`
/ `returned`.

## 5. Idempotency and traceability

Every posting RPC accepts `p_idempotency_key`. `public.idempotency_keys`
(`tenant_id`, `key`, `request_hash`, `result`) stores the request hash and the
result document id. Replaying the same key with the same payload returns the
original result; reusing the key with a different payload raises `23505`
(`IDEMPOTENCY_KEY_REUSED`). Payments, expenses, transfers, inventory adjustments
and counts all carry a `journal_entry_id`, and every mutation writes a row to
`tenant_audit_logs` in the same transaction.

## 6. Reports

`public.get_trial_balance`, `get_profit_and_loss`, `get_balance_sheet`,
`get_cash_flow`, `get_party_statement`, `get_inventory_valuation`,
`get_dashboard` and their JSON variants compute directly from posted journals,
so no report uses cached or client-supplied totals. The balance sheet includes
current-period earnings from revenue and expense accounts so assets = liabilities
+ equity always holds (verified by the SQL test suite).

## 7. Tax

Tax rates are per line (`tax_rate`, `tax_inclusive`), stored on documents and
posted to the tenant's `vat_payable` / `vat_receivable` accounts. Nothing in the
product claims compliance with a particular jurisdiction's e-invoicing or VAT
regime; tenants are responsible for configuring rates and statutory accounts.

## 8. Dart mirror

`packages/accounting_engine` provides `TaxCalculator`, `InvoiceCalculator`,
`PostingTemplate`, `PeriodGuard`, `TrialBalance`, `ProfitAndLoss`,
`BalanceSheet`, `CashFlow` and an in-memory `Ledger` used for offline POS
previews and unit tests. The SQL suite is the authoritative behaviour test.
