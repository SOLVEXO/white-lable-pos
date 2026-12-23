# L1 — Local-first instant checkout (summary)

## Built
- **Write-ahead Charge.** `PosHomeController.completeSale` builds the sale from the on-device catalogue, writes row + receipt snapshot + stock deduction + gap-free local number (`OFF-<device6>-<seq>`) in ONE sqflite transaction, then clears the cart, shows and prints the receipt. No quote call. Server stays authoritative on sync.
- **Sync engine** (`PendingSaleSyncService`): FIFO per session, batches of 25 via `POST /pos/sales/batch` (falls back to one-by-one on an older backend), exponential backoff, triggers: after each sale, reconnect, resume, 60 s timer. Survives kill. One event-loop turn per row decrypted.
- **Reachability** (`ReachabilityService`): `/health/live` ping, 1.5 s timeout, circuit breaker (2 failures or slow probe → local mode; retry 10 s → 60 s).
- **Online-only tenders** (Raast QR, coupon, points redeem, store credit): `OnlineGate`, fast fail ≤ 1.5 s with a plain message; a manager approving WITHOUT internet was NOT possible in L1 (an earlier version of this line said an offline PIN path existed — that was wrong: the approval sheet needs the server). Offline manager-PIN approval is built in L2.3 (see L2_3_SUMMARY.md).
- **Device catalogue** (`CatalogLocalStore` + `CatalogSyncService`): delta sync (`GET /pos/sync/:storeId/catalog`), selling reads only the device; unsynced local sales stay deducted from stock.
- **Status pill** ("All synced" / "N waiting" / "Offline – selling locally" / "N rejected"); Needs attention kept for refusals.
- **Price differences** (backend + app screen under Reports): structured record per sale, threshold per store (default 5 % or fixed, whichever larger), owner alert, report. Tampered price → flagged + alerted; legit older price → accepted quietly; discount without approver → refused as before.
- Backend routes/fields: see `L1_ADMIN_API.md`.

## Tests
- Flutter: full suite 2335 pass; `flutter analyze` only pre-existing items (2 infos in dio_service, 1 unused var in store_release_test).
- New: `l1_local_first_store_test` (9), `l1_sync_engine_test` (16), `l1_charge_test` (8), `l1_catalog_and_reprice_test` (9), `l1_price_differences_view_test` (1).
- Backend: `npm run build` OK; `src/pos` suites 61 suites, all pass (incl. 14 new in `pos.l1-local-first.integration.spec.ts`).
- Perf (HOST Mac, sqflite ffi — NOT a phone): Charge write path p50 ≈ 2.8 ms, p95 ≈ 4.5 ms, max ≈ 100 ms (first call); controller Charge asserted < 300 ms; 2000-sale drain ≈ 10 s, longest event-loop stall 51 ms.
- Existing tests adapted: attention/cash/team/raast mocks stub the new counters; two legacy offline tests pin `localFirstCheckout=false`.

## NOT done / caveats
- No simulator screenshots, no `integration_test` run (8 GB Mac, and the app needs an API; the local API is off-limits). Needs a device run.
- No numbers from a mid-range Android phone.
- No isolate: heavy work is avoided/yielded instead.
- Delta endpoints exist only for the catalogue; customers, price books, promotions keep their existing refresh. Customer-bound price books are applied by the server only.
- UI still blocks adding an out-of-stock item from cached stock.
- Coupon/points/store-credit sale refused at sync goes to Needs attention.
- Field-level encryption only (SQLCipher not approved).
- Genuine offline replays gain the stored `priceDifference` record but no threshold alert.
- Oversell surfacing relies on the existing server `oversold_on_sync` flag (not separately verified in the app).
- Cache age is not yet shown subtly in the sale screen.

## release/1.0.4-111 vs feature/jamibranch
Release-only: 6fd990c (+113), 98fb235 (+112), 110a97f, 2b77d7c (+111), dfbd678 (merge). Feature-only: 546decd (Phase 0 plan). File diff = one `pubspec.yaml` version line. No content divergence.
