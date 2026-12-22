# L1 device check — 2026-12-22

Real phone (Android, model "NIC LX2"), debug build of `feature/jamibranch` run with `flutter run --dart-define-from-file=config/env/prod.json` against the **live API** (`https://api.solvexo.store`), signed in as the owner's test cashier on **Jami store**, register open with Rs500 float. Driven over adb only (screenshots + taps); only small CASH sales of "POS Product" (Rs500) were made. No card / Raast / store-credit, no refunds, returns or voids, no settings changes, no PIN or password typed. The app was never signed out. A temporary debug-only timing line (Charge tap → receipt screen) was used and **removed, not committed**.

Production still runs the L1 backend (deployed 2026-12-21), so none of the L2 / L3 routes exist there.

## Results

| Test | Result | Notes |
|---|---|---|
| a) 10 quick cash sales, online | ✅ with a note | All 10 completed, receipts `ATWY-000001` … `ATWY-000010` (store prefix + 6 digits), pill "All synced" after each. Charge → receipt: **min 566 ms, median 715 ms, max 1250 ms** (1250 first sale, then 841, 835, 793, 651, 595, 669, 705, 724, 566). That is the online path (server answers before the receipt shows), so it is not instant; the first sale is the slowest. |
| b) Offline, 5 cash sales | ✅ selling · ❌ sync (found + fixed) | Wi-Fi off with `svc wifi disable`, data off with `svc data disable` (both worked). Pill "Offline – selling locally" (then "· N waiting"). 5 sales, receipts `ATWY-000011` … `-000015`, Charge → receipt **506–570 ms** (534, 562, 569, 506, 570). Local stock fell 86 → 81 correctly. Network back on: **the 5 sales did NOT sync** — "5 waiting" for 2+ minutes. Cause below. After the fix (hot reload, same phone) the 5 were sent one by one within ~20 s, the pill disappeared, and Orders showed **15 transactions / Rs7,500.00** (all 15). |
| c) Connected, no internet | manual | Cannot be simulated without root without changing global phone settings (private-DNS trick). Left for a hand test. |
| d) Stock 0 warning | not possible | Only one product ("POS Product", stock 96 → 81 after the test); stock was not changed to create the case. |
| e) Exchange / Online orders hidden | ❌ (found + fixed) / ✅ | Online orders: hidden ✅ (no switch on the Orders tab). **Exchange: NOT hidden** — "Start an exchange", "Return without internet", "Exchange without internet" (and the cart's "These are for an exchange") showed on the old backend. Fixed, see below. |

Numbers: the server numbered the 15 sales `POS-000NN` in Orders; the app's own receipt numbers are `ATWY-…`. No `INV-` numbers appeared (the store has no fiscal / tax-invoice numbering).

## Bugs found on the device, and what was done

1. **Offline sales never synced on production (critical).** `POST /api/pos/sales/batch` answers `400 storeId is required` on the deployed L1 backend: `PosEntitlementGuard` looks for `storeId` in the URL, the body root or the query, and the batch body is `{sales:[{sale:{storeId…}}]}`. The route has never worked in production. The app treated 400 as "retry later", so it never fell back to single sends.
   - App: a refused whole batch (400) now falls back to one-by-one sends (`pos_repository.dart`), so tills already in the field recover on the old backend. Test in `test/l31_old_production_test.dart`.
   - Backend: the guard now finds the store in a batch body; the batch route refuses any sale of another store (`BATCH_STORE_MISMATCH`). Specs added. **Needs the production deploy to take effect.**
2. **Exchange UI visible on an old server** — never gated by capabilities (L2.1/L2.2). Now all four entries require the server to advertise `exchanges` (`ServerCapabilities.advertises`, strict). Widget test `test/l31_orders_host_test.dart`.
3. **Calls to routes an old server does not have** (`GET offline-approvers`, `sales/returned`, `customers/sync` → 404 in the console). Each is now skipped quietly unless the capability (`offlineApproval`, `returnedSync`, `customersSync`, `onlineOrders`) is present.
4. **`getPricingDelta` → 403 `POS_PIN_REQUIRED` after every sale (14 times).** The route is checked against a person's role, and the app did not send the employee token. It now sends it, and does not call at all while there is no PIN session.
5. **UI (debug build, this phone, 720×1604):** the receipt card on the sale-complete screen shows "BOTTOM OVERFLOWED BY 12 PIXELS" and clips the last "Cash" row. Not fixed in this pass (cosmetic, debug stripe only, but the row is cut off in release too).

## Console errors seen (whole session)

`getPricingDelta` 403 ×14 (fixed) · `offlineApprovers` 404 ×2 (fixed) · `customersDelta` 404 ×2 (fixed) · `returnedSince` 404 ×1 (fixed) · `submitRawSalesBatch` 400 ×5 (fixed) · `getCatalogDelta`, `customersDelta`, `offlineApprovers`, `returnedSince` "null" errors while the network was off (expected). No exceptions, no database errors, no printing errors (no printer was connected; "Print again" was not pressed).

## Screenshots (`l1_device_check/`)

`03_app` onboarding after the fresh debug install · `05_sell` sell screen · `09_orders` Orders tab on the old backend (exchange entries visible = bug) · `10`–`15` cart, payment, receipt (online) · `16`–`18` offline pill and offline receipts · `19`–`20` "5 waiting" then cleared · `21`–`22` Orders with the 15 sales. Screenshots that showed the phone's own notifications / home screen were deleted.
