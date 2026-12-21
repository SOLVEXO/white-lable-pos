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
