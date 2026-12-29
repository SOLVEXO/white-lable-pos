
## Store branding from the store's website (Phase A)
- Web source: Store.name + (live theme header `logoSource==='custom' ? customLogoUrl : Store.logo`) — what the storefront header renders.
- API (solvexo-api, feature/jamibranch): new read-only `GET /api/pos/store/branding/:storeId` (PosAuthGuard, tenant-checked, tier `cashier`) → {storeId, displayName, logoUrl, updatedAt}. Reason: the public store-theme route has no store name/logo, and the seller routes need owner rights.
- App: `StoreBrandingService` (cache + stale-while-revalidate, cleared by `AppPreferences.onClearAll`), `StoreBrandLogo`, surfaces switched (splash cross-fade, PIN login, owner gate, POS rail/app bar, seller home), receipt falls back to the web logo only when no receipt logo is set.
- Tests: test/store_branding_test.dart (15). API: src/pos/pos-store-branding.spec.ts (4), route-tier + route-gating specs pass.
- Phase A fixes: branding route moved to `pos-store-settings.controller.ts`; updatedAt = max(Store.updatedAt, live theme lastPublishedAt) (published theme only); changed name/url counts as a change; logo download validated (image/* only, <= 2 MB, decodes at a capped size, previous cache kept on failure); 404/501 = silent, asked once per launch.

### Known pre-existing failures (not caused by this work, left alone)
- pos: test/seller_pos_management_test.dart "addRegister reloads all data on success" (fails with the branding changes stashed too).
- solvexo-api: `tsc --noEmit -p tsconfig.json` reports 5 errors in two old specs with broken imports (src/auth/apple-signin-5g1.integration.spec.ts, src/merchant-api/merchant-api.v1.spec.ts); `tsconfig.build.json` is clean. Out of scope by the owner's decision: do not touch.

## Phase B — demo tour (status)
- Written: integration_test/demo_tour/ (tour.dart driver + ch01…ch15, own flutter_test_config allowing LAN API hosts only), tool/demo_tour.sh, docs/DEMO_TOUR.md; Android cleartext http only in the debug + profile manifests (release manifest unchanged).
- INCIDENT (stopped): the local API was first started with `node dist/main` from solvexo-api/, which loaded `.env` -> the remote Mongo database `edudeen` (another product's). ~11:45-11:57 PKT on 2026-12-11; stopped by PID. Report given to the owner; nothing was undone on that database.
- API for the demo now: `solvexo-api/dev/demo-api.sh` (env file `.env.demo` created by the owner, empty cwd, DB-name guard against DEMO_DB_NAME, side-effect flags). `tool/demo_tour.sh` re-checks the database name and masks the password / PIN.
- NOT yet run on the phone: no chapter has been executed on a device; the owner runs `tool/demo_tour.sh 1` and pastes the output.

## Printing programme — P1 printer framework (status: built, awaiting owner approval)
- Audit: docs/printing_p1_audit.md. New code: lib/app/printing/ (models, drivers, raster, transport, ui). `ThermalPrinterService` is now a facade over per-device profiles; the receipt/tax-doc/daybook byte builders are untouched (golden thermal tests unchanged and green).
- Layers: transport (Network, Bluetooth Classic, BLE [iOS via print_bluetooth_thermal; Android = needs approval], USB stub, SystemPrint PDF fallback, VendorSdk interface) · language (EscPos/Tspl/Zpl/Cpcl drivers, each with a raster path) · role (receipt/label/kitchen).
- Profiles stored in pref `pos_printer_profiles_v1`; the old single printer migrates once to profile `receipt-main`; legacy keys keep being mirrored (safe downgrade).
- Bug caught by the golden snapshots: command text lost CR/LF (control chars → '?'); fixed in PrintDriver.ascii / LabelJob.latin1Safe.
- Design guard: label_rasterizer.dart allow-listed (printer bitmap, not UI); baseline stays empty.
- No new package. No API / database touched. Tests: test/printing/* (68) + golden_printing/*.

## Printing programme — P2 barcode generation (status: built, awaiting owner approval)
- Backend (solvexo-api): barcode.util (GS1 EAN-13 check digit, in-store prefix 20–29), unique partial index storeId+barcode on live variants, routes under catalog-admin/barcodes (check, per-variant generate, bulk generate with dry run + expectedCount), tier manager-with-limit, capability `barcodeGenerate`, audit rows; scripts/report-duplicate-barcodes.ts must be run on production data BEFORE the index is deployed.
- App: Generate barcode on item edit + after creating a product, inline server check of a typed code (blocks save), Products & pricing → "Generate missing barcodes" (count → confirm → batches). Online only; hidden when the server lacks `barcodeGenerate`.
- Tests: test/p2_barcodes_test.dart (14) + backend barcode.util (7), integration on the in-memory Mongo (16), route tiers / capabilities / report script. No local API, no real database.

## Printing programme — P3 labels (status: built, awaiting owner approval)
- Backend: per-store synced label templates (`label-templates/:storeId` GET/PUT, capability `labelTemplates`), `priceMinor` on inventory rows (additive), BARCODE_TAKEN 409 on every write path, archive releases the barcode (`archivedBarcode`), new-product `generateBarcodes` in the same create. Tests on the in-memory harness only.
- App: lib/app/printing/labels (template, shared layout for preview/print/sheet, A4 sticker sheet 65/40/24 with start position, batch print with Cancel), template editor, entry points (product page, after receive, stock-list multi-select, price-change reprint prompt).
- Tests: test/p3_labels_test.dart, test/printing/labels_test.dart, goldens label_*.txt. Screenshots (P2 + P3, one simulator): docs/printing_p2p3_screens.
- Open: A4 sheet geometry is Avery-style approximate; real-device label checks go in the P4 checklist.

## Printing programme — P3 fixes + P4 docs (status: built, awaiting owner approval)
- Labels always scan: no SKU-as-Code128 fallback (the till's catalogue lookup matches barcodes only, so a SKU code could never be found). Print is held back with "N items have no barcode" → "Generate barcodes now" (per-variant server route, manager approval on a cashier till) / Cancel. A barcode with characters no printer can draw is blocked, not printed altered. Test: generate → print (native bytes + decoded raster dots) → addProductByBarcode adds the right variant.
- Preview = print: label printers default to image mode (presets, wizard, stored profiles without a mode); native mode is labelled "Faster, but text may differ from the preview" and its preview uses the printer's fixed-pitch font cells and the same cut (one `NativeFont` table shared by the TSPL driver, layout and preview). Goldens: label_layout_longname_{native,raster}, label_preview_longname_{native,raster}.
- A4 sheets: per-device, per-layout X/Y calibration (±5 mm, 0.5 steps) + "Print alignment test" (outlines only).
- Screenshots re-shot on the one simulator: docs/printing_p2p3_screens (p3_02/p3_03 were showing the finished state; fixed). New: p3_09–p3_12.
- docs/PRINTERS.md written (docs only; nothing run on hardware). First POSPRO check: TSPL polarity / Invert image.

## L2.2 — sale ledger + offline returns/exchanges (22 Dec 2026)
On-device encrypted sale ledger (written with every sale, pruned to 30 days/5000), offline RETURNS and EXCHANGES from it with `expectedCreditMinor` (server answers `CREDIT_MISMATCH` before writing → row parked), cash legs offline, card/bank/credit/QR legs fail fast, queued behind the original by key, home-cart exchange mode. Backend NOT merged/deployed. Tests: l22 (18), backend l2 spec (19), full Flutter 2409, src/pos 990. Details + honest limits: `docs/pos-blueprint/L2_2_SUMMARY.md`. Phone never connected.

## L2.1 — Exchanges (exchange-credit money design) + offline customers (22 Dec 2026)
Backend `solvexo-api` feature/jamibranch (NOT merged, NOT deployed). Exchange = new sale paid first by an internal `exchange_credit` tender (no drawer/terminal effect, own report line), only the difference moves real money (cash/card/split/refund choice), later returns go back through the original tenders; Find-sale field; one combined exchange receipt; payment-mix/daybook specs. Offline: backend exchange by `key:<idempotencyKey>` + `lineIndex`, app queue rows replayed alone/in order (tests) — the offline exchange SCREEN is NOT done (needs an on-device return ledger, see `docs/pos-blueprint/L2_SUMMARY.md`). Part C done: customers delta-sync endpoint, sealed local customer store, offline attach/add with phone dedupe, sale-queue id mapping. Phone never connected.

## Repository rules
- **Never merge into, push to, reset, revert or force-push `main` in either repo (`pos`, `solvexo-api`) unless the owner explicitly asks for it in that message.** Work only on `feature/jamibranch`; no PRs or merges either. (Owner, 15 Dec 2026: pos `main` currently points at `317f3f9` — the Phase A branding + demo tour fast-forward — and stays as it is; GitHub branch protection on `main` is being added by the owner.)
- **Backend deployed (owner's explicit request, 15 Dec 2026):** `solvexo-api` `feature/jamibranch` was merged into `main` and pushed — merge commit `1363fab9` (backup tags `backup/pre-deploy-main-2026-12-15` = `950f42e0`, `backup/pre-deploy-main-2026-12-15b` = `383eae63`). The service auto-deployed (new build 13:59 UTC; `/api/pos/capabilities` lists `barcodeGenerate` and `labelTemplates`; the branding route answers 401 without a token). Rollback: `git revert -m 1 1363fab9` and a normal push. **The `pos` repo rule is unchanged:** no merge into or push to `pos` `main` without the owner's explicit ask in that message.
- **Backend L1/L1.1 deployed (owner's explicit request, 21 Dec 2026):** `solvexo-api` `feature/jamibranch` merged into `main` and pushed — merge commit `411a7551` (backup tag `backup/pre-deploy-main-2026-12-21` = `e944ce8d`). Build time changed 09:56 → 13:14 UTC; `/api/pos/capabilities` now adds `localFirstSales`, `salesBatch`, `pricingSync`, `deltaSync`, `priceDifferences` (still has `barcodeGenerate`, `labelTemplates`); the batch and sync routes answer 401 without a token. Rollback: `git revert -m 1 411a7551` and a normal push. The `pos` `main` rule is unchanged.

## Printing programme — darkness / speed control (status: built, awaiting the real-device run)
- Label printers: Darkness slider in the Add-printer wizard (starts at the preset's default, "Preset default" button) and in Settings → Printers → sliders icon (new printer settings sheet with Speed, Invert image and "Print test label" beside the controls). Darkness is stored and sent in each language's own scale: TSPL `DENSITY` 0–15 (default 8), ZPL `~SD` 0–30 (default 15; replaces the old relative `^MD`), CPCL `TONE` 0–200 (default 0 = printer's own; sent only when > 0; unverified). Speed 1–6 only for TSPL/ZPL (the CPCL driver sends none). Changing the language resets to that language's default.
- Golden bytes changed on purpose: zpl_native, zpl_raster, label_zpl_native (`~SD08^XA…`, no `^MD`), cpcl_native / cpcl_raster (`TONE 8`, the fixture sets darkness 8 explicitly).
- Tests: test/printing/density_test.dart (10). docs/PRINTERS.md updated (3.6, troubleshooting, POSPRO checklist step 5).

## Parity programme — Phase 0 plan (status: written, awaiting owner approval)
- docs/pos-blueprint/PARITY_PLAN.md: audit of 15 capabilities (Done/Partial/Missing with file evidence), per-phase design (L1–L12), backend routes/tiers, migrations, risks, estimates, approvals needed, TO ADD LATER list, 5 open questions.
- Key findings: checkout still waits on a quote call (queue is only the fallback); `promotions` module is paid ad placement, automatic discounts live in `discounts/`; no pickup/local-delivery on orders; no l10n/Urdu font; gift-card routes are not POS-authenticated; scale prefixes 21–23 collide with the in-store barcode range 20–29.
- No code, no API, no database touched. No package added.

## Parity programme — Phase L1 local-first checkout (status: built, awaiting owner approval)
- Charge writes the whole sale + receipt + stock to the encrypted queue in one transaction, then prints; no quote call. Batched background sync (`POST /pos/sales/batch`), reachability breaker, device catalogue delta sync, online-only tender fast-fail, calm status pill, "Price differences" report (backend + app).
- Tests: Flutter full suite 2335 pass; backend `src/pos` all pass; `npm run build` OK. Perf numbers are host-machine only. No screenshots / integration_test run. See docs/pos-blueprint/L1_SUMMARY.md and L1_ADMIN_API.md.

## Parity programme — Phase L1.1 fixes (status: built, awaiting owner approval)
- Customer price books priced on the till (new pricing delta feed), stock never blocks a sale (warn + sell anyway, store setting "Block sales when stock is 0", default OFF), register receipt numbers (R1-000123, no OFF-/OFFLINE on normal receipts), older-backend contract proven by test, "Prices updated … ago" label (amber after a per-device age, default 24 h).
- See docs/pos-blueprint/L1_1_SUMMARY.md and the L1.1 section of L1_ADMIN_API.md.

## L3.7 — network resilience, sales pagination, failure log (23 Dec 2026)
Reachability: shared keep-alive probe, adaptive timeout (4–8 s), any answer = up (4xx too), instant failures weigh double, 3-timeout threshold, 3 s→15 s recovery, connectivity-change probe. Sales list: load-more trigger + "Load more" button, observable totals card. NetLog: one rate-limited, PII-free line per network failure (`solvexo.net`). pos only. Tests l1_sync_engine (reachability groups), l37, l38. Release: see merge entry below.

## L5 — gift cards + automatic promotions (23 Dec 2026) — PARTIAL (engine + API + repository built; till screens still to wire)
**Built (backend, solvexo-api):** `api/pos/gift-cards/:storeId` balance / sell / activate / topup / redeem / reverse (idempotent by `ref`/`saleRef`, conditional `$inc`, same cards as the storefront); `GET api/pos/sync/:storeId/promotions` delta with tombstones; `AutomaticDiscount.pos` (quantity_tier / bundle_price / time_window / exclusive / onlyPos, hidden from storefront checkout when `onlyPos`); capabilities `giftCards`, `promotions` (backcompat spec updated). Hand-off docs: `solvexo-api/docs/parity/GIFT_CARDS_POS_ADMIN_API.md`, `PROMOTIONS_ADMIN_API.md`. Tests: `pos-gift-cards.service.spec.ts` (4), backcompat/capabilities/mass-assignment suites (26).
**Built (app):** `PromotionEngine` (pure Dart, minor units: % / fixed / category / BOGO / tiers / bundle / time window / segment / min order; stacking: coupon + automatic unless exclusive, never below zero), `PromotionGuard` (below cost / max discount → manager), `PosRepository.giftCard*` + `promotionsDelta`, `GiftCardTender` (online-only, 1.5 s fast-fail, offline/unsupported messages). Tests `l5_promotion_engine_test.dart` (10), `l5_gift_card_tender_test.dart` (3).
**TO ADD LATER (L5):** wire the engine into the cart/checkout (`LocalPricer` hook, promotion receipt lines, manager approval prompt), promotions cache store + sync service, gift-card screens (sell / top-up / balance / tender button), server-side re-check of promotion lines on sale sync, web admin screens.

## L10 — Urdu (23 Dec 2026) — PARTIAL (infrastructure + receipts; screen-by-screen translation continues)
**Built:** `flutter_localizations` + Noto Nastaliq Urdu font (OFL recorded, `docs/L10_URDU.md`); `AppLocalePreference` (en/ur, Western digits default + Urdu digits switch, device preference kept on sign-out); GetX translations with ~50 core words; RTL via locale; Settings → Language; Urdu receipt labels through raster printing (`ReceiptLabels`). Tests `l10_urdu_test.dart` (4) + 611 related tests pass.
**TO ADD LATER (L10):** wrap the remaining screen labels in `.tr` (+ Urdu entries), `localDigits` on amounts in UI, mirrored icons review on a real device, Urdu product names on labels check on printer.

## L7 — weighing-scale barcodes (23 Dec 2026) — PARTIAL (parser, config, hardware interface + mock, generator guard; cart/weight entry not wired)
**Built:** server `generateInStoreEan13` never produces prefixes 21/22/23 (`isScaleReservedPrefix`); app `ScaleBarcodeParser` (configurable `ScaleRule`s: price- or weight-embedded EAN-13, optional inner check digit, weight step, check digit always verified — a bad label is never guessed), `priceForWeight`, `ScaleHardware` interface + `NoScale` + `MockScale`, `stableWeight()`. Tests `l7_scale_barcode_test.dart` (6) + `barcode.util.spec.ts`.
**TO ADD LATER (L7):** cart support for fractional quantity / sell-by-weight lines (unit price per kg + manual weight entry dialog) and the scan hook in `addProductByBarcode`; per-store rule settings screen/API; scale-prefix collision report for existing barcodes; real scale hardware (serial/USB/BLE, Sunmi built-in) behind `ScaleHardware`.

## L6 — smart home grid (23 Dec 2026) — PARTIAL (API + model + resolver; sell-screen tiles/editor not wired)
**Built:** server `GET/PUT api/pos/store/home-grid/:storeId` (+ `/suggestions` from the last 30 days' sales, never auto-applied), capability `homeGrid`, route tiers, audit; app `HomeGrid`/`HomeTile` model (per-store + per-register lists, dead-tile filtering, pin/unpin/move), repository methods. Tests `pos-home-grid.spec.ts` (3), `l6_home_grid_test.dart` (3). Hand-off: `solvexo-api/docs/parity/HOME_GRID_ADMIN_API.md`.
**TO ADD LATER (L6):** render the tiles on the Sell screen, manager "Edit grid" mode with suggestions sheet, local cache of the grid, web admin editor.

## L4 — customer-facing display (23 Dec 2026) — PARTIAL (protocol, pairing, publisher/receiver, mock transport; no screen / LAN / relay yet)
**Built:** `CustomerDisplayState` (customer-safe only: lines, totals, payment QR, thank-you, store branding; versioned JSON), `DisplayTransport` interface + `InMemoryDisplayTransport`, 6-digit pair code, `CustomerDisplayPublisher` (numbered, fire-and-forget — never blocks a sale) and `CustomerDisplayReceiver` (newest wins, ignores late/unknown messages). Tests `l4_customer_display_test.dart` (4).
**TO ADD LATER (L4):** the display screen widget (cart/QR/thank-you, branding), LAN transport (dart:io WebSocket, till as server), server-relay fallback endpoint, Android secondary-display (own Kotlin Presentation code), cart controller hook + Settings → Customer display pairing.

## L11 — insights (23 Dec 2026) — PARTIAL (server insights + summary text built; app card/screens and scheduled send not built)
**Built:** server `GET api/pos/insights/:storeId?days=` (best sellers, reorder suggestions with lead-time/cover maths and estimated cost, slow movers, dead stock, margin alerts) and `/summary` (today vs yesterday text); `reports.view` permission; cost keys registered in the cost-visibility registry (margin alerts withheld when costs are hidden); capability `insights`. App: `Insights` models + `draftPoLines()` + repository calls. Tests: `pos-insights.service.spec.ts` (5), cost-visibility registry, `l11_insights_test.dart` (2). Hand-off `solvexo-api/docs/parity/INSIGHTS_ADMIN_API.md`.
**TO ADD LATER (L11):** home "daily summary" card + Insights screens, creating the draft PO from `draftPoLines()` through the supply route (one supplier per PO), scheduled end-of-day send (e-mail via existing channel; WhatsApp needs a Meta-approved template), per-store thresholds.

## L12 — device fleet + What's new (23 Dec 2026) — PARTIAL (server complete; app heartbeat/What's-new sheet not wired)
**Built (server):** `POST api/pos/fleet/heartbeat` (app version/build, OS, queue size, last employee, optional coarse location; answers a pending remote sign-out once), `GET api/pos/fleet/store/:storeId` (owner: devices, online, outdated, queue totals), `POST …/:deviceId/logout` (remote sign-out, audited; revoke already existed), `GET api/pos/fleet/whats-new?since=` + admin CRUD of `pos_release_notes` (`content.manage`); capability `fleet`. **App:** `heartbeatBody`, `WhatsNewTracker` (silent on fresh install, once per update, never early), repository calls. Tests `pos-fleet.service.spec.ts` (4), `l12_fleet_test.dart` (4). Hand-off `solvexo-api/docs/parity/FLEET_ADMIN_API.md`.
**TO ADD LATER (L12):** periodic heartbeat timer + acting on `forceLogout` (sign out), "What's new" sheet after an update, native app version (needs `package_info_plus`, not approved — release script passes `--dart-define=APP_VERSION/APP_BUILD` meanwhile), opt-in location permission prompt, web dashboard screens.

## L8 — restaurant mode (23 Dec 2026) — PARTIAL (setup API + local ticket/kitchen logic; screens, printing and LAN/relay KDS not built)
**Built:** server `GET/PUT api/pos/store/restaurant/:storeId` (per-store `enabled`, floors → tables with seats/position, kitchen stations ← categories, courses; owner writes, audited; capability `restaurant`). App: `RestaurantSetup`, tickets (dine-in / takeaway / delivery), `TicketOps` (split a line, split bill evenly, merge, move table — quantities and money conserved), `KitchenRouter` (unsent units by station, course hold-back, nothing lost for category-less lines), `KitchenQueue` (kitchen-display order + bump). Tests `l8_restaurant_test.dart` (6), `pos-home-grid.spec.ts` restaurant cases (2).
**TO ADD LATER (L8):** table/floor screens + open-ticket list on the Sell screen, local persistence of open tickets, kitchen printer routing through the printer service (per-station printer), kitchen display screen + LAN transport (reuse L4 `DisplayTransport`) with server-relay fallback, restaurant setup editor, completing a ticket into the normal sale path.

## L9 — Android POS terminals (23 Dec 2026) — PARTIAL BY DESIGN (interface + detection + mocks; no vendor SDK)
**Built:** `VendorSdk` interface (built-in printer, cash drawer, customer display, scanner), `TerminalDetector` (Sunmi / iMin / PAX / Newland by maker, brand, model; phones/tablets = none), `VendorSdkRegistry` (no adapter registered → null, so every caller keeps its normal path), `printWithFallback`, `MockVendorSdk`. Tests `l9_terminal_test.dart` (4).
**TO ADD LATER (L9):** real Sunmi / iMin / PAX adapters (SDKs not approved), native `Build.MANUFACTURER/MODEL` lookup via our own Kotlin MethodChannel (feeds `DeviceIdentity`), routing receipt printing / cash drawer / customer display through the registry, built-in scanner stream into the Sell screen.

## Leftovers (23 Dec 2026)
**Tracking details:** the online-orders LIST card now shows "carrier · tracking number" for shipped orders (the detail screen already had the shipping card).
**NOT built — single-step exchange for online orders at the till:** it needs a new money path (return + linked exchange sale with exchange credit, stock and finance entries) on the server's order/sale code. Left for a reviewed change rather than rushed in; today it works as two steps (return at the till, then a normal sale with the credit).

## UI wiring round — L12 fleet (23 Dec 2026)
`package_info_plus` (^9, already in the tree via wakelock_plus; now a direct dependency) feeds `AppVersion` at boot — About, the heartbeat and What's new show the installed version. `FleetService` (started in main): heartbeat every 5 min and on reconnect (queue size, signed-in employee, OS); on `forceLogout` it syncs the queue first (20 s cap), then locks the till and ends the owner session — nothing is discarded; "What's new" bottom sheet once after an update (silent on fresh install). Tests `l12_fleet_service_test.dart` (4).
**Still open:** location — needs a location package (not approved); the opt-in is not built.

## UI wiring round — L5 promotions + gift cards (till)
- `PromotionCache` (lib/app/data/promotions/promotion_cache.dart): delta sync of `/pos/sync/:store/promotions` (cursor, tombstones, `policy.maxDiscountPercent`), saved on the device, loaded offline, refreshed every 10 min and when the server link comes back.
- Cart: `PosHomeController.promo` / `promoLines` apply the cached promotions with the same engine as the server (shared fixtures); a typed manual discount or loyalty points wins (promotions step aside); a coupon stacks on what is left; an exclusive promotion that wins blocks the coupon. Totals, cart rows ("Promo: name") and receipts (discount label, online + offline) show them.
- Sale payload: `promotions` + discount = their sum (local-first AND live); live quote sends `applyPromotions` and adopts the server's list when it differs. Server re-checks (PROMOTION_NOT_VALID live; offline difference recorded + flagged).
- Manager approval prompt when the promotion discount is above the store's max % (below-cost is checked by the server — the till has no cost data).
- Gift cards: `GiftCardSheet` (balance / sell+activate / top up / pay), tender as a split row (`other`, masked reference `GC:••1234` on the wire), redeemed at Charge (online-only, fast-fail), given back on a definite failure or abandoned checkout, persistent reversal retry (`GiftCardReversals`), "Gift card" line on receipts.
- Tests: `w_l5_cart_promotions_test`, `w_l5_gift_card_cart_test` (+ the existing L5 engine/tender tests).

## UI wiring round — L10 Urdu
- Every static user-visible string in `lib/app/modules`, `app/printing/ui`, `app/components`, `core/design/components`, `data/services` and the repository's user messages now goes through `.tr` (≈1,270 strings), and values-in-strings through `'… @a0 …'.trParams({...})` (134 templates). Urdu texts live in `lib/app/l10n/ur_part1..5.dart` (English text = key; a missing entry falls back to English).
- Not converted (101, listed in `test/fixtures/untranslated_baseline.txt`): strings whose values are built with nested quotes / plural conditionals — TO ADD LATER, mostly plural suffixes.
- Urdu digits (۰-۹): `Money.format` (all on-screen amounts) and every `DateFormat(...).format(...)` in the screens (44 sites) go through `localDigits` when Urdu + the digit switch are on. Receipts/labels keep their own formatters (image mode prints Urdu receipts — round 1).
- Guard tests: `w_l10n_guard_test` fails on (a) a new bare `Text('…')`/label/title/hint/tooltip/snackbar string, (b) a `.tr` string with no Urdu entry. `w_l10n_rtl_test` mounts the sale screen in Urdu at phone + tablet size (RTL, Urdu words, no overflow) and checks Urdu digits.

## Standing rule — driving the phone with adb (2026-12-28, from the owner)
Before EVERY tap / type / keyevent batch, check the foreground app: `adb shell dumpsys window | grep -E 'mCurrentFocus|mFocusedApp'`. Continue ONLY if it is the POS app (`com.solvexo.solvexo_pos`).
- If anything else is in front (Instagram, WhatsApp, the dialer, the launcher, a system dialog): STOP at once. Do not tap or type anything. Tell the owner.
- To bring the POS app forward: `adb shell monkey -p com.solvexo.solvexo_pos 1` (or `am start`), then re-check the foreground before acting.
- Never type credentials via adb unless the POS login screen is confirmed in front (take a screenshot and look first).
- Reason: on 2026-12-28 an `adb install` left Instagram in front; the login script's taps and typing went into it and a screenshot showed the owner's feed.
- Enforced in the helper scripts (`fg.sh` guard called by `tap.sh` and `login.sh`; `login.sh` also needs `CONFIRMED_LOGIN_SCREEN=1`); on-device scripts (`sales.sh`, `one.sh`) must be preceded by a manual `fg.sh` check.
