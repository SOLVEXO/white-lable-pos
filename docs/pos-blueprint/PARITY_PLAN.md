# Solvexo POS — Shopify/Square parity plan (Phase 0, no code)

Branch `feature/jamibranch` in both repos. Written 21 Dec 2026. Status: **awaiting owner approval**.

How this audit was done: read-only inspection of `pos/lib`, `pos/pubspec.yaml`, `solvexo-api/src` (controllers, schemas, services). Nothing was run: no API, no database, no simulator. "Done" means the code path exists and I read it. It does not mean it was tested on a device. Items I only grepped for are marked *(grep)*.

Status key: **Done** / **Partial** / **Missing**.

---

## 1. Audit

| # | Capability | Status | Evidence and gap |
|---|---|---|---|
| 1 | Local-first checkout | **Partial** | The offline queue is solid: `lib/app/data/local/pending_sale_local_store.dart` (sqflite, fields sealed by `queue_cipher.dart`, original idempotency key, `clientCreatedAt`, `settingsVersion`, `sessionId`), `pending_sale_sync_service.dart` (FIFO per session, backoff, resume, Needs-attention). Server replay: `pos.service.ts` (`parseOffline`, offline window, flag `price_changed_while_offline` at line ~1117). **But the queue is only the fallback.** `PosHomeController.completeSale()` (`pos_home_controller.dart:1229`) runs `_quoteCart` (a network call) before every Charge, then `_sendSale`, and queues only if that fails. The cashier waits on the network, and a repriced total pops a "new total" confirmation. Reachability is interface-only (`network_status_service.dart` says so itself). There is no isolate use (the only `compute` is the CSV import). No delta sync: no `updatedSince` on any POS catalog route. Provisional receipt numbers exist (`ReceiptData.forOfflineSale`), but I did not confirm they are gap-free per device. |
| 2 | Exchanges | **Missing** in POS; **Partial** in backend | POS returns exist (`modules/pos_returns/`, `POST api/pos/sales/:id/refund`, `pos-credit-note.schema.ts`, `pos_credit_note_model.dart`). The word "exchange" appears nowhere in `pos/lib` except URLs. The backend has storefront-order exchange logic (`orders/order-exchange.service.ts`, `order-exchange.util.ts`) that works on `orders`, not POS `sales`, so it can't be reused directly. |
| 3 | Online orders in POS (pickup / local delivery / ship from store) | **Missing** | No POS module or route reads storefront orders. `orders/schemas/order.schema.ts` has `fulfillmentType` = physical/digital/mixed only: **no pickup or local-delivery concept**. `shipping-zones/shipping-rate.util.ts` mentions pickup only as a rate label *(grep)*. `fulfillment-services/` and the courier modules handle shipping carriers. Needs a data-model addition. |
| 4 | One inventory (online + store) and cross-channel returns | **Partial** | Stock is already per `StoreLocation` (`pos/schemas/store-location.schema.ts`, `pos-inventory.service.ts`, `inventory/`). POS sales write the same variant stock the storefront reads. `pos.online-stock.integration.spec.ts` proves an offline oversell (stock ≤ 0) blocks online purchase. Missing: location-level availability for the storefront (it reads variant-level `stock`), and returning an **online order** at a till. |
| 5 | Customer-facing display | **Missing** | No code *(grep: `customer display` returns nothing)*. `qr_flutter` exists (Raast QR screen: `pos_home/qr/`). |
| 6 | Gift cards | **Partial** (backend only) | `gift-cards/` has issue, adjust, disable, transactions, `findRedeemable`, `redeemAtOrderPlacement`, `restoreOnRefund`. All of it is **seller-admin or storefront-checkout**. There is no POS-authenticated route (`PosAuthGuard`, device token) for sell/activate/top-up/balance/redeem. POS app has zero gift-card code. |
| 7 | Promotions / automatic discounts | **Partial** (backend) | **Correction to the brief:** `promotions/` is the *paid ad-placement* module (Stripe pay/confirm, impressions, clicks). It is not a discount engine. The right module is **`discounts/`**: `AutomaticDiscount` schema supports percentage / fixed / **bogo** (`buyQuantity`/`getQuantity`/`getDiscountPercent`) / free_shipping, scope store/category/products, `startsAt`/end, segment, min purchase. It is used by storefront checkout. The POS pricing path (`pos-pricing.util.ts`, `sales/quote`) does not apply it. No quantity tiers, no bundle price, no time-of-day rule. In the POS app, coupons (`coupon_sheet.dart`) and price books (G4.5) are the only price rules. |
| 8 | Smart home grid | **Missing** | The sale screen is a catalogue grid with categories (`product_grid.dart`, `category_sheet.dart`). No favourites or configurable tiles. *(grep: "favorite" only matches UI icons.)* |
| 9 | Weighing-scale barcodes | **Missing** | No weight units on the variant (`pos_product_model.dart` has `unlimitedStock`, options, no unit or weight flag). Scanner lookup is `products/barcode/:storeId/:barcode`, exact match. In-store barcode generator: `solvexo-api/src/products/barcode.util.ts` (GS1 EAN-13, prefix 20–29). That range **collides with scale prefixes (21/22/23)**, hence the P2 migration. |
| 10 | Restaurant mode (tables, tickets, kitchen routing, KDS) | **Missing** (printer role only) | `PrinterProfile` has a `kitchen` role (`printing/models/printer_profile.dart`, `printer_setup.dart`) but nothing routes items to it. Held sales exist (`pos_held_sales/`, `POST sales` status held, `sales/:id/complete`). They are the nearest thing to open tickets: no table, course, split or merge. |
| 11 | Android POS terminals (Sunmi/iMin) | **Partial** (stub) | `printing/transport/printer_transport.dart` + `route_availability.dart` define a `VendorSdk` transport with a stub. No device detection (the Sunmi/iMin hits are comments and the stub). No cash-drawer or secondary-screen path. |
| 12 | Urdu UI and Urdu receipts | **Missing** | No `flutter_localizations`, `Locale`, ARB files or RTL handling in `lib/` or `main.dart`. All strings are inline English. Fonts bundled: Inter, Manrope, DM Sans, Roboto: **no Urdu (Nastaliq/Naskh) font**. Receipt PDF/ESC-POS builders use the Latin/CP437 route (`receipt_escpos_builder.dart`, `asciiSafeMoney`). Image-mode printing exists (`printing/raster/doc_raster.dart`), the right base for Urdu receipts. Backend has `ui-locales/` and `translations/`, aimed at the storefront. |
| 13 | Insights: reorder suggestions | **Partial** | `inventory/demand-forecast.util.ts` (Holt smoothing + weekday seasonality, honest fallback), `pos-supply.service.ts` uses it, app has `pos_stock_ops/views/draft_po_sheet.dart` (draft PO) and low-stock lists. |
| 13b | Insights: slow movers, dead stock, margin alerts, daily summary | **Partial** | Pulse/profit/products/hourly reports (`pos-reports.controller.ts`), `pos-inventory` expiry/low-stock, `dashboard_pulse.dart`. No slow-mover / dead-stock / margin-alert endpoints and no daily summary card. `admin-digest/` is a **platform-admin** digest, not per-store. Messaging channels exist (`messaging-channels/`, WhatsApp, SMS, e-mail via `otp/services/email.service`), plus `pos-receipt-delivery.service.ts`. Reusable for the owner summary. |
| 14 | Device fleet API | **Partial** | `pos-device.schema.ts`: name, platform, status, `lastSeenAt`, `lastIp`, revoke. Routes: `devices/me`, `devices/:storeId`, `.../revoke`. Missing: app version, build, logged-in staff, queue size, location, remote sign-out command (`devices/me/sign-out` is the device signing itself out). |
| 15 | Release notes / "What's new" | **Missing** | `onboarding-slides/` (module + app fetch) is first-run slides, and `admin-announcements/` is platform-level *(grep)*. Neither is a per-version release-note list. `CHANGELOG.md` is developer-facing. |

**Already strong, so reuse and don't rebuild:** idempotent sale API, offline window and replay flags, Needs-attention flow, manager approvals (online only — CORRECTION: there was no offline PIN verification; it arrives in L2.3), device tokens (`PosAuthGuard`), route tiers (`pos-route-tiers.ts`), capabilities (`pos-capabilities.controller.ts` + `ServerCapabilities`), audit log, price books, modifiers, store credit, loyalty, Raast QR, printer framework P1–P3.

### Things in the brief I want to flag now
1. **`promotions` ≠ discounts** (row 7). L5 builds on `discounts/` (`AutomaticDiscount`).
2. **"Encrypted SQLite"**: today it's plain sqflite with **field-level encryption** (`queue_cipher.dart`, key in Keychain/Keystore). Whole-DB encryption (SQLCipher) needs a new package. I'll keep field-level (no new package) unless you want SQLCipher, in which case I'll bring you the licence/size note first.
3. **Server must accept the sold price.** Today an online sale whose `clientTotal` differs from the server's is refused ("does not match", `pos.service.ts`). That's why the quote exists. L1 therefore needs a backend change. Local-first sales are sent in the existing offline-replay mode (`parseOffline`: accepted at the device price, flagged `price_changed_while_offline`). I add a structured `priceDifference` record and a report on top of that. See L1.
4. **Offline window.** Replay is limited by `offlineWindowMs`. A sale older than that goes to Needs-attention. L1 keeps this but makes the window visible to cashier and manager ("oldest unsynced sale: N h").
5. **Pakistan specifics.** Tax and fiscal (FBR) stay as they are. Anything FBR/Raast-provider/card-gateway specific goes in TO ADD LATER.

---

## 2. Phase designs

Common rules for every phase: additive, backward-compatible API changes only. New routes get a `pos-route-tiers.ts` entry plus a capability flag in `pos-capabilities.controller.ts` so the older-backend mode (`ServerCapabilities`) keeps working. Money stays integer minor units (`Money`, `pos-money.util.ts`). No package without approval. Web admin UI is someone else's: I deliver endpoints + a `*_ADMIN_API.md`.

Estimates are working days for one engineer including tests, screenshots, docs.

### L1 — Local-first instant checkout (est. 9–11 d, highest risk)

**Design**
- *Critical path:* Charge → `LocalPricer` (pure Dart, from cache) → one sqflite transaction writes the sale row **and** the receipt snapshot **and** the local-stock decrement **and** the local receipt counter → receipt shown/printed → `SyncEngine.kick()`. No `await` on HTTP anywhere in `completeSale`. The Raast QR confirmation and coupon/credit checks happen *before* the Charge button (they're tender-collection steps, see item 7).
- *LocalPricer:* reuses `PosTotals`, `catalog_pricing_cache.dart`, modifiers, price books and coupon data cached from settings. L5 adds promotions to it. Output is deterministic, with golden tests against the server's `pos-pricing.util.ts` for parity.
- *SyncEngine* (one class replacing the three services' scheduling; the three stores stay): FIFO per session, batches, exponential backoff with jitter, triggers: reconnect, app resume, 60 s timer, post-sale. Survives kill (state is only in SQLite). Heavy work (JSON build/parse of batches, cipher) runs in a worker isolate via `Isolate.run`/`compute` (SDK built-in, no package). The sqflite calls themselves are already off the UI thread (platform channel).
- *Reachability:* `ReachabilityService` = connectivity interface + `GET /health` (existing `health/` module) ping, 1.2 s timeout, every 15 s while idle and on demand, **circuit breaker**: 2 consecutive failures/slow (>1.5 s) → OPEN (local mode, banner "Offline – selling locally"); half-open probe every 10–30 s. `BaseClient` uses it to fail fast instead of waiting out Dio timeouts.
- *Receipt numbers:* per-device monotonic counter in SQLite (same transaction as the sale, so a crash can't skip or duplicate). Format `<deviceShort>-<n>`. Server `INV-` number linked on sync (`noteSynced` exists) and used for reprints/online links. The "Fiscal pending" behaviour is unchanged.
- *Background caches:* delta sync by `updatedAt`, plus tombstones for deletions, for catalog, prices, stock, customers, price books, modifiers, settings. Cache age shown as a subtle label. Selling never waits.
- *Online-only tenders* (Raast, coupon, store credit/loyalty spend): `OnlineGate.run(timeout: 1.5 s)` → clear message "Needs internet — pick another payment" on failure. (CORRECTION, L2.3: there was NO offline manager-PIN path; manager approvals offline were not possible until L2.3 — see L2_3_SUMMARY.md.)
- *Stock:* local decrement in the same transaction. On sync the server result updates the cache. Oversell is already flagged server-side (`needs-review`); L1 surfaces it in Needs-attention with a clear reason. Never blocks the sale.
- *Sync UI:* one calm chip (All synced / N waiting / Offline – selling locally). Needs-attention untouched.

**Data model (app):** new sqflite tables/columns (migration in `_open` upgrade, rows keep working): `device_counters`, `sale_stock_effects`, `price_difference` (per sale, line level), `cache_meta` (per collection: `lastUpdatedAt`, age), `sync_state`. Existing `pending_sales` gets `localNumber`, `priceDiffMinor`.

**Backend (solvexo-api):**
- `POST api/pos/sales`: accept a `localFirst: true` marker (or reuse the offline path) → store the sold price, compute server price, persist `priceDifference { lines:[{variantId, soldMinor, serverMinor}], totalMinor }` on the sale, flag as now. Never rejects on price alone (still rejects on tampering guards, e.g. discount permission).
- Delta endpoints: `GET api/pos/sync/:storeId/{catalog|customers|price-books|settings}?updatedSince=<iso>&cursor=` returning changed rows + `deleted[]` + `serverTime`. Tier: any POS device. Capability `deltaSync`.
- `GET api/pos/reports/price-differences/:storeId` (seller tier) + app report screen.
- Batch submit `POST api/pos/sales/batch` (idempotent per item, capability `salesBatch`); the single-sale route stays for older backends.

**Migration/backfill:** `updatedAt` index on catalog collections where missing (additive indexes, deployment note); no data backfill. App SQLite migration only.

**Risks:** (a) price-parity drift between Dart and server pricing → shared golden fixtures, server stays authoritative for the report; (b) clock skew on `clientCreatedAt` (existing `CLOCK_SKEW_MS` guard); (c) double-decrement of stock after sync (cache is replaced by server stock, not decremented again); (d) a settings change (tax rate) mid-queue → `settingsVersion` already travels with each sale; (e) 300 ms on a mid-range phone depends on printing: printing is fire-and-forget after the receipt screen shows. I'll measure on the simulator only and say plainly that a real mid-range Android has not been measured.

**Tests:** as you listed. 500-sale timing test and 2000-queue drain (frame-time sampling via the widget test binding) run against a fake server. Crash tests use a kill-injection hook in the store transaction. Backend: in-memory harness only.

### L2 — Exchanges (est. 4–5 d)
- App: new `pos_exchange` module reusing `pos_returns` (sale lookup, line picker, approvals, `return_math.dart`) and the sale cart. One screen flow: find original (scan receipt QR / search INV-/OFF-/local number, local queue first) → items back → add new items → net amount (pay or refund, cash offline) → one document.
- Backend: `POST api/pos/sales/:saleId/exchange` creating a **sale linked to a credit note** in one transaction (`exchangeGroupId` on both), net tender recorded as one payment or refund, stock in and out, audit entry, `exchange` approval permission (same tier/limits as returns). Idempotent. Offline: queued as an `exchange` op in the same queue (FIFO behind the original sale if it's still unsynced).
- Data: `Sale.exchangeGroupId`, `PosCreditNote.exchangeGroupId`, permission key `exchanges`. Backward compatible.
- Risks: exchanging a sale that is itself still queued (needs local sale lookup + dependency ordering); refund-method rules when the net is negative offline (cash only, same rule as offline returns today).

### L3 — Omnichannel (est. 10–12 d, largest backend design)
1. *Online orders tab.* Backend: add `fulfillment: { method: 'ship'|'pickup'|'local_delivery'|'ship_from_store', locationId, status, readyAt, handedOverAt, deliveryAddress, deliveryFee }` to the order (new field; the existing `fulfillmentType` physical/digital stays untouched). Storefront checkout needs a way to choose pickup/local delivery. **That's customer-side web work and outside this task**: I build the order field and the POS side, and the storefront owner sets it. Until then pickup/local orders can only be created from the till (item 4). POS routes: `GET api/pos/online-orders/:storeId?status=&since=`, `POST .../:orderId/status` (new → preparing → ready → handed_over / out_for_delivery → delivered), `POST .../:orderId/handover` (scan QR token), `GET .../:orderId/packing-slip`. Events via the existing notifications/messaging module so the buyer gets the status update. A POS badge via polling the delta endpoint + FCM if existing.
2. *One inventory:* storefront reads availability per location (`AVAILABLE_STOCK_EXPR` in `common/stock-availability.util.ts`): extend to sum selected locations; POS sale sync already decrements, so "immediately after sync" holds. Add a test that a POS sale lowers storefront availability.
3. *Cross-channel returns/exchanges:* `POST api/pos/online-orders/:orderId/return` reusing `orders/order-returns.service.ts` logic with `restockLocationId` = till's location; exchange via L2 linking to an order instead of a sale.
4. *Buy in store, ship to customer:* `POST api/pos/sales` with `fulfillment` block creates a paid POS sale **and** a linked online order in `new` state in the same flow.
- Risks: ownership of the storefront checkout; the order schema is shared with the buyer app (additive only, documented in `docs/buyer_app_changes.md`); "ship from store" depends on `fulfillment-services`/couriers: I'll include only if routes exist, else TO ADD LATER.

### L4 — Customer-facing display (est. 6–7 d)
- Mode A: till publishes a `DisplayState` (cart lines, totals, discounts, QR payload, loyalty prompt, thank-you, store branding) over a **LAN WebSocket** using `dart:io` `HttpServer` + `WebSocket` (built-in, no package). Pairing: till shows a QR (`qr_flutter`, present) with host/port/token. Display device scans (`mobile_scanner`, present). Fallback relay through the server: a small authenticated store-scoped pub/sub route (`/api/pos/display/:storeId/:pairId`) on Socket.IO if the existing `messaging.gateway.ts` can carry it, otherwise long-poll. Display shows the last state and keeps working without internet on LAN.
- Mode B: Android presentation display needs a platform channel (Kotlin `Presentation`/`DisplayManager`), which is **our own native code, not a package**. I'll write it only if you agree. Android `FlutterEngine` for a second display is non-trivial, so I'll scope it in L4 and ask before starting it.
- Risks: iOS local-network permission prompt; hotspots that block client-to-client traffic (hence the relay fallback); screen-privacy settings.

### L5 — Gift cards + promotions (est. 7–8 d)
- Gift cards, backend: POS routes under `api/pos/gift-cards/:storeId`: `sell` (issue + take payment as one sale line), `activate`, `topup`, `balance` (by code/scan), `redeem` as a tender inside `POST sales` (atomic `GiftCard` decrement with the sale idempotency key, reusing `redeemAtOrderPlacement` internals and `restoreOnRefund` on refunds/exchanges). Tier: sell/redeem any cashier with permission, top-up/adjust manager. Redeem is **online-only, fast-fail 1.5 s** (an offline redeem could double-spend, so that's a deliberate rule).
- Gift cards, app: sell (physical code scan or digital by phone/e-mail through the existing delivery), balance check, tender in payment sheet.
- Promotions, backend: extend `discounts/` `AutomaticDiscount` with `kind`: `quantity_tier`, `bundle_price`, `time_window` (day-of-week/hours), reusing bogo/percent/fixed. Add `GET api/pos/sync/:storeId/promotions` (delta) and apply the same engine in `sales/quote` and at sale-sync validation (the server recomputes and records `priceDifference`). Stacking rules: best-single or stack flag; documented. Tests mirror the app's calculator via shared JSON fixtures.
- Promotions, app: `PromotionEngine` (pure Dart) inside `LocalPricer`, plus a receipt line per promotion (`receipt_data.dart` already has a promotion hit *(grep)*: verify at build time).
- Admin: `GIFT_CARDS_POS_ADMIN_API.md`, `PROMOTIONS_ADMIN_API.md`.
- Risks: duplicated pricing logic (mitigated by shared fixtures); coupons-vs-promotion stacking rules need your call (assumed: coupon and manual discount can't combine, as now; promotion + coupon allowed unless flagged exclusive).

### L6 — Smart home grid (est. 4–5 d)
- Data: `HomeGridLayout { storeId, registerId?, tiles:[{type: product|category|discount|action, refId, label, color, position}], version }` stored per store with an optional per-register override. Backend `GET/PUT api/pos/home-grid/:storeId` (read: any device; write: manager tier), included in delta sync. Cached locally, editable on the till by managers (works offline: queued edit with last-write-wins on `version`).
- Suggestions: `GET api/pos/home-grid/:storeId/suggestions` from the store's own sales (top sold 7 d). Shown as "Suggested: add?", never auto-applied.
- App: tile grid as the first tab of the sale screen, drag-reorder (Flutter built-in `ReorderableGridView` doesn't exist, so I'll use the built-in `ReorderableListView` or a long-press move menu; no package).
- Risks: layout on phone vs tablet (existing breakpoints in `core/design/responsive`).

### L7 — Weighing-scale barcodes (est. 5–6 d)
- Config (store setting, in `pos-settings`): `scale: { enabled, prefixes:[ '21','22','23' ], itemCodeLen, valueLen, valueKind: 'price'|'weight', decimals }`, validated (lengths sum to 12 with prefix, prefix not colliding with anything else).
- Parser (pure Dart + mirror in TS for server-side validation): EAN-13 check-digit verify, split prefix/item/value, map item code to variant via a new `scaleCode` field (or SKU) on the variant; produce line qty (weight) or price override.
- **Generator reservation:** `products/barcode.util.ts` currently picks from 20–29. Change it to draw only from the prefixes in 20–29 **not reserved**. Reserved = the store's configured scale prefixes plus a platform default (21, 22, 23 reserved by default even if the store hasn't configured a scale). Migration: a script reports (does not rewrite) existing generated barcodes that fall in a reserved prefix. Rewriting printed barcodes is your call. Test: generator never returns a reserved prefix across a large random sample, plus the migration report.
- Sold-by-weight: variant fields `unit: 'each'|'kg'|'g'`, `soldByWeight`; the cart supports decimal qty and a manual weight entry sheet; stock decrements in the unit. Receipts show "0.350 kg @ 500.00/kg". Server `sales` accept decimal quantity for such variants only.
- Scales: `ScaleReader` interface + `MockScaleReader`. **Hardware packages (BLE/serial) go to you with licences. Not added.**
- Risks: stock logic assumes integer quantity (`pos.service.ts`, stock `$inc`): needs a careful audit, and lots (`pos-lot`) when weight-sold.

### L8 — Restaurant / food mode (est. 12–14 d; second-largest)
- Store setting `mode: 'retail'|'restaurant'` (default retail, nothing changes for existing stores).
- Data: `Table { floorId, name, seats, x, y }`, `Floor`, `Ticket` (an evolution of held sales: `type: dine_in|takeaway|delivery`, `tableId`, `covers`, `courses[]`, `lines[].course`, `lines[].kitchenStatus`, `lines[].firedAt`). Backend routes under `api/pos/restaurant/:storeId/{floors,tables,tickets}`; tickets sync like held sales; kitchen tickets generated per fire.
- Kitchen routing: category → printer role `kitchen` mapping (store setting; multiple kitchen printers by category). Kitchen chit rendering through the existing raster/ESC-POS layer.
- KDS: tablet mode (like L4 pairing) subscribed to the LAN socket on the till. Server-relay fallback uses the same pub/sub as L4. Bump/recall/timers local, state mirrored to the server.
- Split/merge bills: by item, by seat, or equal parts. Splitting produces N sales from one ticket with the same table.
- Local-first: tickets live in SQLite, so every operation works offline.
- Risks: large UI surface; inconsistency between the till's local ticket and the KDS during LAN loss (last-writer + per-line status, no deletes).

### L9 — Android POS terminals (est. 2 d now, +4–5 d after SDK approval)
- Now: `DeviceProfileDetector` using `device_info` from Dart `dart:io` + a tiny native `Build.MANUFACTURER/MODEL` channel (our own code), mapping to `sunmi|imin|generic`. Surface capability flags (builtInPrinter, cashDrawer, secondaryScreen). The `VendorSdk` transport stays a stub; fallbacks (Bluetooth/network/PDF) unchanged.
- **STOP point:** the Sunmi (`sunmi_printer_plus` / AIDL SDK) and iMin SDKs need packages or AARs. I'll bring name, licence (from pub.dev/vendor), size, and reason before touching `pubspec.yaml`/Gradle.
- Cannot test without hardware: marked TO ADD LATER (device verification).

### L10 — Urdu (est. 10–12 d, mostly the string sweep)
- l10n via **`flutter_localizations` + `intl` ARB** (both are Flutter-SDK/`intl` already a dependency; `flutter_localizations` is an SDK package, but it is technically a new `pubspec` entry. I'll ask before adding it). Sweep: extract every inline string in ~45 modules to ARB, enable RTL, Urdu digits optional (Western digits default, setting for Eastern-Arabic/Urdu digits), `intl` date formats for `ur`. Per-user language stored on the employee profile (server-synced) + per-device override.
- Fonts: need an Urdu font (**Noto Nastaliq Urdu**, SIL OFL 1.1, or **Noto Naskh Arabic**, SIL OFL 1.1). Bundled as asset ≈ 1.2 MB (Nastaliq) — **approval requested here, not added.**
- Product names: add `nameUr` (variant/product, optional) with fallback to the English name; catalog admin form field; included in delta sync.
- Urdu receipts: rendered by `doc_raster.dart` to a bitmap (Flutter text engine handles shaping), printed in image mode. Receipt template gets a language selector. ESC-POS text mode stays English-only. PDF receipts embed the font subset.
- Risks: the string sweep is the cost and the regression risk, so I'll do it module by module with a guard test (like `design_guard_test`) that fails on new inline UI strings in migrated modules; layout overflow in RTL; ZPL/TSPL label printers (Urdu labels = raster only).

### L11 — Insights (est. 6–7 d, backend-heavy)
- Backend `api/pos/insights/:storeId/...` (seller tier, hide-costs respected via the existing `cost-visibility.interceptor.ts`):
  `reorder-suggestions` (reuse `demand-forecast.util.ts` + lead time per supplier + low stock → `POST .../draft-po` creating a draft PO through `pos-supply.service`), `slow-movers`, `best-sellers`, `dead-stock`, `margin-alerts` (needs cost → manager+ and hidden when costs are hidden), `daily-summary` (sales, top items, cash variance, returns).
- Daily summary delivery: scheduler job (existing `scheduler/`, `queues/`) at store-local end of day → owner via existing messaging channels (e-mail via `EmailService`; WhatsApp only when the store already has the channel and template approved). Setting `insights.dailySummary { enabled, channel, time }`.
- App: dashboard "Daily summary" card and an Insights screen. No external AI.
- Risks: heavy aggregations: pre-aggregate daily (reports already have `pos-reports.perf.spec.ts` for guard); WhatsApp templates need Meta approval → TO ADD LATER if absent.

### L12 — Fleet + release notes (est. 4 d)
- Fleet: heartbeat `POST api/pos/devices/me/heartbeat` (app version/build, OS, locationId, queue size, current employee, lastSeen, reachability state) every few minutes and on sync. Admin routes: `GET api/pos/devices/:storeId/fleet`, `POST .../:deviceId/remote-sign-out` (sets a flag the device reads on its next heartbeat or request, token-revocation service exists: `pos-token-revocation.service.ts`), existing `revoke`. `POS_FLEET_ADMIN_API.md`.
- What's new: `ReleaseNote { version, build range, title, bullets[], locale, publishedAt }` with platform-admin CRUD (for the web admin) and `GET api/pos/release-notes?since=<version>` (device tier). App shows a sheet once per new version (+ list under More → What's new). Cached locally, works offline.

---

## 3. Order, dependencies, totals

L1 → L2 → L3 → L5 → L6 → L7 → L4 → L8 → L9 → L10 → L11 → L12 as you wrote, with two notes:
- L2 and L5 depend on L1 (`LocalPricer`, `SyncEngine`, local numbers).
- L10 (l10n) is cheaper if done **before** L6–L8 add many new strings. If you agree, I'd move the *string extraction* part earlier. Alternative: each new phase ships its strings in ARB-ready form (constants) at no extra cost. I'll default to that unless you say otherwise.

Total estimate ≈ 80–95 working days; L1 alone is ~10.

## 4. Approvals I'll ask for (nothing added yet)
| Item | Needed by | Note |
|---|---|---|
| SQLCipher (whole-DB encryption) | L1 (optional) | field-level encryption stays default |
| `flutter_localizations` (Flutter SDK, BSD-3) | L10 | |
| Urdu font asset: Noto Nastaliq Urdu (SIL OFL 1.1) ≈ 1.2 MB | L10 | |
| Sunmi / iMin SDK | L9 | licences quoted before any add |
| Scale BLE/serial package | L7 | interface + mock first |
| Native Kotlin code for second display / device model | L4B / L9 | our own code, no package |

## 5. TO ADD LATER (cannot be finished without outside input)
- FBR route/docs: adapter + mock stays (existing `FBR_PLAN.md`).
- Raast provider sandbox: adapter + mock stays.
- Card gateway: adapter + mock only.
- Real scale hardware, Sunmi/iMin devices, customer second screen: interfaces and fallbacks only.
- WhatsApp daily-summary template approval (Meta).
- Storefront customer-side selection of pickup/local delivery (web owner).
- Web admin screens for gift cards, promotions, fleet, release notes, home grid: endpoints + `*_ADMIN_API.md` only.
- Real mid-range Android performance measurement (simulator numbers only until then).

## 6. Questions for you (answers change the design; defaults in brackets)
1. L1: OK to send local-first sales in the existing offline-replay mode so the server never refuses on price? [yes]
2. L3: should the till be able to create pickup/local-delivery orders even before the storefront can? [yes]
3. L5: may a coupon and an automatic promotion stack on one sale? [yes unless the promotion is marked exclusive]
4. L7: for already-printed in-store barcodes in 21/22/23, report only, or re-issue? [report only]
5. L10: Western digits by default in Urdu mode? [yes, with a switch]
