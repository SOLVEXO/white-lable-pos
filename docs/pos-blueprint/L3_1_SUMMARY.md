# L3.1 — device-check fixes + L3 follow-ups

## From the phone check (details in `L1_DEVICE_CHECK.md`)
- **Offline sales did not sync on production**: `POST sales/batch` has always answered 400 there (the entitlement guard could not find the store). App: a refused batch falls back to one-by-one sends. Backend: the guard reads the store from a batch body, and a sale of another store in a batch is refused (`BATCH_STORE_MISMATCH`). The backend part takes effect with the production deploy.
- **Capability gating, one central check** (`ServerCapabilities.advertises`, strict; `has`, which allows one try while nothing is known yet): Exchange entries (Orders tab ×3, cart, sale detail) need `exchanges`; no call is made to `offline-approvers`, `sales/returned`, `customers/sync`, `online-orders` or the pricing feed unless the server lists `offlineApproval`, `returnedSync`, `customersSync`, `onlineOrders`, `pricingSync`.
- **`getPricingDelta` 403 `POS_PIN_REQUIRED`**: the route is judged against a person's role; the app sent no employee token. It now sends it, and does not call while there is no PIN session.

## L3.1 items
1. **Location**: stock leaves the order's own location only (`onlyLocationId`): till-created → the till's location (`posFulfillment.locationId`); otherwise `Order.fulfilmentLocationId`; otherwise the store location named like `pickupLocation.name`; otherwise the old behaviour. The variant total and the reservation are released in one update (`stock` and `committedStock` in one pipeline update) and the location row is decremented with a conditional (`$gte`) update. There is no cross-collection transaction in the order code, so the two writes are not one DB transaction. If the location holds fewer units than the order needs it goes to 0 and no other location is touched. Cancelling releases the reservation and moves no location stock. Same rule for the "paid → completed" paths and manual bank-transfer approval.
2. **Push notifications — NOT built, waiting for a decision.** The till app has only `firebase_core` and `firebase_crashlytics`; receiving a push needs `firebase_messaging` (BSD-3-Clause, official FlutterFire, pub.dev "Flutter Favorite"). The latest (17.x) needs `firebase_core ^5`; the app is on `^3.6`, so the compatible line is 15.x. Needs a till push-token registry, a send on new online order ("New online order #1234", no customer data, data payload for tap-to-open) and the till's tap handler. The existing seller push ("New order received", to the owner's Solvexo app) already exists and carries only the order number.
3. **Tax rounding on till-created orders**: now ONE rounding for the whole order, the same rule as a POS sale (`computeTotals`: tax = round((taxable subtotal − discount) × rate)) and as storefront checkout (one live tax figure for the store's taxable subtotal, then spread over its items). Before: per line. Example 3 × 0.10 at 5% → per line 0.03, per order 0.02 (what a POS sale charges). The per-item share on the order record is allocated by largest remainder so the items add up to the order tax.
4. Full Flutter suite re-run, widget test for the "Sales | Online orders" switch (`test/l31_orders_host_test.dart`).

## Tests
Backend: `pos.l3-online-orders.integration.spec.ts` now 16 (5 location, 3 tax), `pos-entitlement.guard.spec.ts` +1, `pos.l1-local-first.integration.spec.ts` +1. App: `l31_old_production_test.dart` (4), `l31_orders_host_test.dart` (4).

## Not done
- Push notifications (needs the package decision).
- Receipt card "bottom overflowed by 12 pixels" on a 720×1604 phone (sale-complete screen) — the shared receipt panel's footer needs to scroll when the QR card is shown. Cosmetic but the last row is cut off.
- Test (c) connected-but-no-internet and (d) stock 0 were not done on the device (see `L1_DEVICE_CHECK.md`).
