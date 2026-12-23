# L1 — backend endpoints for the web admin ("Price differences" + settings)

Built in `solvexo-api` (branch `feature/jamibranch`). The web admin UI is built by another agent; this is what it can call.
All routes are under the existing POS auth (`PosAuthGuard`): an owner/manager session or a POS device token. Money is in the store currency's **minor units** (`*Minor`) unless a field says otherwise.

## 1. Price differences report

`GET /api/pos/reports/price-differences/:storeId`
Tier: `manager-with-limit` (see `pos-route-tiers.ts`).

Query: `from`, `to` (ISO dates, on the sale's own time), `alertOnly=true` (only the ones that crossed the owner's threshold), `page` (default 1), `limit` (default 30, max 100).

Response `data`:
```json
{
  "pagination": { "page": 1, "limit": 30, "total": 4, "totalPages": 1 },
  "sales": [{
    "_id": "…", "saleNumber": "INV-…", "provisionalNumber": "OFF-AB12CD-0007", "createdAt": "…", "employeeName": "…",
    "total": 120.5, "currency": "PKR", "currencyExponent": 2, "needsReview": true,
    "priceDifference": {
      "lines": [{ "variantId": "…", "sku": "TEA-1", "qty": 2, "soldMinor": 100, "serverMinor": 1000, "verified": false }],
      "differenceMinor": -1800,
      "serverSubtotalMinor": 2000,
      "deviceTotalMinor": 200,
      "serverTotalMinor": 2000,
      "thresholdMinor": 100,
      "hasUnverified": true,
      "alert": true,
      "recordedAt": "…"
    }
  }]
}
```
* `differenceMinor` = Σ (sold − server) × qty over the differing lines. Negative = the customer was charged **less** than the server price.
* `verified: true` = the sold price equals a price the variant legitimately had inside the offline window (price history) → recorded quietly, never alerted.
* `alert: true` = at least one line is **unverified** and |difference| is above the threshold. Those sales also carry the flag `price_difference_alert` (so they show in `GET /api/pos/sales/needs-review`), an audit entry `sale_flag_price_difference_alert` and an activity-log entry `pos_price_difference_alert` (category `security`).
* A sale made at the server's own price has no `priceDifference` (the field is absent / null).
* Customers are **never** re-charged: the sale is recorded at the sold price.

## 2. Alert threshold (per store)

Read: `GET /api/pos/store/settings/:storeId` → `data.priceDifference = { percent, fixedMinor }` (defaults `5` and `0`).
Write: `PATCH /api/pos/store/settings/:storeId` with `{ "priceDifference": { "percent": 5, "fixedMinor": 500 } }` (owner; either key optional).
Threshold = `max(percent × server subtotal, fixedMinor)`; `percent` 0–100, `fixedMinor` a whole number ≥ 0.
In-app alert switch: `alerts.priceDifferences` (boolean, default true) lives next to the other alert prefs.

## 3. Endpoints the till uses (documented for completeness, no admin screen needed)

| Route | Tier | Purpose |
|---|---|---|
| `POST /api/pos/sales` with `offline: true, localFirst: true` | cashier | a sale the till priced and recorded locally first; sold price accepted, difference recorded; coupon / points / store credit re-validated live |
| `POST /api/pos/sales/batch` | cashier | up to 25 queued sales, oldest first, each answered on its own (`results[]`: `ok`, `status`, `code`, `message`, `retryable`, `duplicate`, `data`) |
| `GET /api/pos/sync/:storeId/catalog?updatedSince=&cursor=&limit=` | cashier | catalogue delta (variants changed since, `deleted.variantIds/productIds`, `serverTime`, `more`, `nextCursor`) |

Capabilities added to `GET /api/pos/capabilities`: `localFirstSales`, `salesBatch`, `deltaSync`, `priceDifferences`.

## 4. Guardrails (unchanged rules the new path still obeys)
* A discount needs a manager token (`x-pos-employee-token` of a manager; judged as of the sale's time) — a local-first sale without one is refused exactly like an offline replay or an online sale.
* The sold price is accepted either way, but only a price the variant had inside the window is "verified"; anything else is flagged `unverified_price` and — above the threshold — alerted.
* Genuine offline replays (no `localFirst`) behave exactly as before: same acceptance, same flags (`unverified_price`, `price_changed_while_offline`); they only gain the stored `priceDifference` record (no threshold alert).

---

# L1.1 additions

## `GET /api/pos/catalog-admin/price-books/:storeId/sync` (capability `pricingSync`, tier cashier)
Delta feed for the till's local pricing. Query: `updatedSince` (ISO), `cursor`, `limit` (≤ 2000, default 1000).
Response `data`: `{ currency, currencyExponent, serverTime, more, nextCursor, books[], customers[] }`.
- `books`: every price book changed since `updatedSince`, **first page only** (same shape as the list endpoint: `entries[{variantId, priceMinor}]`, window fields, `inForce`). Inactive books are sent too (`active:false`).
- `customers`: `{ id, priceBookId }` for customers whose assignment changed (keyset on `updatedAt,_id`). `priceBookId: null` = the assignment was removed (or the customer deleted). A full snapshot (no `updatedSince`) lists only customers that have a book.
- Only ids: no customer details.

## Customer search rows now carry `priceBookId` (additive).

## Store setting "Block sales when stock is 0"
`security.blockSalesAtZeroStock` (boolean, default **false**) via `PATCH /pos/store-settings/:storeId` `{ "security": { "blockSalesAtZeroStock": true } }`; also in `securityPrefs` of `GET pos/settings`. OFF = the till warns and lets the cashier sell anyway; ON = the till refuses to add an item whose cached stock is ≤ 0 (grid and scanner). The server never refuses an offline / local-first sale for stock: it records it, takes stock negative and flags `oversold_on_sync` (Needs attention + `GET pos/sales/needs-review/:storeId`).

## Receipt numbers
Normal receipts are numbered per register: `<register code>-<6 digits>` (e.g. `R1-000123`), gap-free per device and register code. The till sends it as `provisionalNumber: "OFF-R1-000123"` (the DTO regex is unchanged, so an older backend accepts it); `GET pos/sales/lookup` finds a sale by `R1-000123`, `OFF-R1-000123`, `INV-…`, and the old `OFF-<device>-<4 digits>` numbers. Admin screens should show `OFF-<code>-<6+ digits>` as `<code>-<digits>`.

---

# L2 — exchanges (backend)

`POST /api/pos/sales/:saleId/exchange` — tier `cashier` (same rules as a return), POS plan required (it sells). Headers: `Idempotency-Key` (**required**), `x-pos-employee-token`.

Body: `{ "return": <body of POST sales/:saleId/refund, items required>, "sale": <body of POST sales — the new items and what the customer pays for them>, "clientCreatedAt"?: iso }`.

What it does: checks the return first without writing (status, quantities, return window, manager approval / limits, store-credit limit, open shift for a cash refund) → makes the new sale (key `<key>:sale`) → makes the return (key `<key>:return`) linked to it. Both documents keep their real tenders. Retrying the same request after a crash between the two legs finishes the missing leg (`409 EXCHANGE_INCOMPLETE` is returned if the return leg fails after the sale was made; repeat the same request).

Response `data`: `exchangeId` (= id of the new sale), `direction` (`customer_pays` | `store_refunds` | `even`), `returnedMinor`, `newMinor`, `netMinor`, `customerPaysMinor`, `storeRefundsMinor`, `sale` (the new sale, with `exchange`), `returned` (the refund result incl. `creditNote`).

Links: `sale.exchange {id, returnedSaleId, returnedSaleNumber, refundId, creditNoteNumber, returnedMinor, newMinor, netMinor, direction}`, `creditNote.exchangeId`, `refund.exchangeId`; audit action `sale_exchanged`. Capability feature `exchanges`.

## L2.1 — exchange credit (supersedes the "gross legs" money note above)

The value of the returned items is an internal tender **`exchange_credit`** on the new sale (never accepted from a request; neither cash nor store credit; no drawer/terminal effect):
`payments[]` of the new sale = `{method:'exchange_credit', amount:X, source:[{method, amount, approvalCodeRef?}]}` (+ the customer's real payment for the DIFFERENCE, any tender/split; cash change is worked out on the difference only). `source` = the returned value pro-rated over the ORIGINAL sale's tenders.
The credit note / refund tenders = `exchange_credit X` ("applied to exchange", no money out) + only the real money paid back when the returned value exceeds the new total (`refundTo`: `original` | `cash` (exchange only) | `store_credit`).
A later return of the new sale expands `exchange_credit` through its `source`: card stays card (with the original slip's approval code), bank stays bank, cash stays cash; the real-money part follows the new sale's own tenders. A sale paid with exchange credit cannot be voided (`VOID_EXCHANGE_SALE_USE_RETURN`); a Raast-paid original cannot be exchanged yet (`EXCHANGE_RAAST_NOT_SUPPORTED`).
Reports: `GET reports/payments` returns `exchange_credit` as its own method row (paid on the new sale, refunded on the credit note, net 0); the shift report's payment mix counts the money under the original tenders and adds `summary.exchangeCredit {count,totalMinor}`; shift counters and the daybook never move for it. Response `data` of the exchange adds `exchangeCreditMinor`, `paidMinor`, `refundedMinor`.

## L2.1 — exchange by idempotency key (offline replay)
`POST /api/pos/sales/key:<originalIdempotencyKey>/exchange` — same body as the id form, but `return.items[]` may use `lineIndex` (0-based line of the original sale) instead of `saleItemId`. The sale is looked up by its key within `sale.storeId`; not there yet → `409 ORIGINAL_NOT_SYNCED` (retry later). A bad `lineIndex` → `EXCHANGE_BAD_LINE`. `RefundItemDto.saleItemId` is now optional in the DTO; the plain refund route still requires it (`saleItemId is required`).

## L2.1 — customers delta sync
`GET /api/pos/customers/sync/:storeId?since=<iso>&cursor=<mark>&limit=<1..500, default 200>` (seller token, `customers.view`). Response `data`: `currency`, `currencyExponent`, `items[]`, `hasMore`, `nextCursor`, `serverTime`. Items: `{id, deleted:false, name, phone, email, priceBookId, userId, updatedAt, creditBalanceMinor, loyaltyPoints, loyaltyTier}` or a tombstone `{id, deleted:true, updatedAt}`. Keyset on `(updatedAt, _id)`: send back `nextCursor` as `cursor` until `hasMore` is false; keep the last `nextCursor` for the next delta. A first call without `since`/`cursor` returns live customers only. Balances are last-known as of this answer (they move by ledger events, not by edits to the customer). Capability `customersSync`. Create-by-phone dedupe (`POST customers/:storeId`: same phone returns the existing customer, `existing:true`) is what offline-created customers rely on.

## L2.2 — offline returns
`POST /api/pos/sales/key:<originalIdempotencyKey>/refund` (and `…/exchange`): body adds `storeId` (needed for the key form), `items[].lineIndex` (instead of `saleItemId`), `expectedCreditMinor` (the credit the till worked out; a different server number → `409 CREDIT_MISMATCH`, nothing written; also checked in the exchange's return leg before anything is made), `offline: true` + `clientCreatedAt` (ISO; the return-window days and the PIN session are judged as of that moment, never later than now, never before the sale). Original not on the server yet → `409 ORIGINAL_NOT_SYNCED` (retry). Error codes: `CREDIT_MISMATCH`, `ORIGINAL_NOT_SYNCED`, `RETURN_BAD_LINE`, `EXCHANGE_BAD_LINE`.

## L2.3 endpoints
- `GET /api/pos/offline-approvers/:storeId` (device or owner): `{deviceKey, approvers:[{employeeId,email,name,role,active,pinVersion}], serverTime}` — never a PIN or hash.
- `GET /api/pos/offline-approvals/:storeId?page=&limit=` (manager PIN session / owner): audit entries `offline_approval_used` (metadata: nonce, at, deviceId), newest first. For the web admin's "Offline approvals" review.
- `POST /api/pos/offline-approvals/:storeId/report` `{token, at, purpose, documentType?, documentId?}` → `{accepted}`; invalid ones are audited `offline_approval_rejected`.
- `GET /api/pos/sales/returned/:storeId?since=&limit=` → `{sales:[{saleId, idempotencyKey, returned:[qty per line]}], cursor, hasMore}` (≤ 30 days).
- Sales and credit notes gain `approvedOffline` (bool). Capabilities: `offlineApproval`, `returnedSync`.
- Audit actions: `offline_approval_used`, `offline_approval_reported`, `offline_approval_rejected`.
