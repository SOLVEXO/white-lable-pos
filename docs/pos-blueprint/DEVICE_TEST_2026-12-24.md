# Device test, 2026-12-24

Android phone (720x1604), debug build against the production API, store **"Jami store"** (confirmed on the employee-login screen), manager account. Driven through adb. No PIN or password was typed: the user logged in. Only cash was used. No card or Raast payment, no deletion, no sign-out, and no store, payment or KYB settings were changed. Restaurant mode was left off.

Screenshots are in `device_test_2026-12-24/`. Screenshots showing notifications or other apps were deleted. The customer-display screenshot (it shows the LAN IP) was not kept.

**Nothing was fixed. This is a report only.**

## Results

| # | Step | Result | Notes |
|---|------|--------|-------|
| A1 | Shift, cash sale, refund, even exchange, receipts | ✅ | Sale ATWY-000034, refund (CN-000002), exchange (CN-000003 plus new sale). See the receipt-currency note under bugs. Screenshots: `a1_*` |
| A2 | Network off, 3 sales, network on, "All synced" | ✅ (slow) | 3 offline sales queued ("3 waiting"). After Wi-Fi/data came back, `POST /sales/batch` fired after about 1 min and Settings then showed "All synced". Screenshot: `a2_offline_pill` |
| A3 | Online orders | ◐ partial | The courier order (#ORD-…8731, JAMI RAZA, Courier, PKR 650.00, Cash on delivery, New) is visible under "Online orders (1)". **Not tested:** push arrival and tap-to-open need the user to place a new website order. Screenshot: `a3_online_orders` |
| A4 | Sales "Load more" reaches the shift total, Expected cash matches | ❌ | The Sales list shows **one** sale (POS-00038). The shift has 37 transactions and no "Load more" appears. The summary tiles read "Rs0.00, 0 txns (loaded)". See B1. Screenshots: `a4_*`. Expected cash itself is consistent with Home, the Session report and the Close dialog (Rs19,000, later Rs19,200). |
| A5 | Pill stays online for 5 minutes | ✅ | Online from 14:50 to 15:03 with no "Offline" flip in the periodic screenshots (sampled, not continuous). Recovery after toggling Wi-Fi took about 1 to 1.5 min (see B9). |
| B6 | Promotions ("Promo:" line) | ⏭ skipped | No automatic promotion appears on the cart. The app syncs `/sync/<store>/promotions` (seen in the console), but the response body is not logged. I did not create a promotion, per the brief. **Report: no automatic promotion is visible on this store.** |
| B7 | Gift cards | ✅ with caveats | Sold a Rs300 card (GCB5AB-EE0B54, active). Balance check: Rs300. Redeemed as a "Bank / Other" tender with reference `GC:…` (Rs300 card plus Rs200 cash), and the sale completed (POS-00044). Offline: "Gift cards needs an internet connection and the server is not answering. Choose another way to pay, or try again in a moment." appeared at once. See B2 and B10. Screenshots: `b7_*` |
| B8 | Urdu | ⚠️ works, many defects | RTL layout, mirrored nav and Urdu digits all work. See B3 to B5. Switched back to English. Screenshots: `b8_*` |
| B9 | Weighing scale | ◐ partial | **Store settings → Weighing scale** (not under Settings) has the default rules 21 (price) and 22 (weight). "Try a label": `2212345012503` gives "Weight label: item 12345, 1250 g". `2212345012508` (bad check digit) gives "Not a scale label (or the check digit is wrong)". **Skipped:** adding a rule, typing a weight barcode in Sell, editing the weight from the cart chip, and a part return by weight. The store has no weighed product, and I did not edit the catalog. |
| B10 | Home grid tiles | ✅ | Added "Hold sale" and "Gift card" tiles as manager and saved. With Wi-Fi and data off, the tiles still show. |
| B11 | Insights, PO, end-of-day e-mail | ◐ partial | **More → Insights** opens and shows "Best sellers: POS Product ×41". Skipped: the home summary card, the draft PO (no reorder suggestion, the PO screen needs a supplier, and I did not create one), and the end-of-day e-mail (not found outside the owner-locked Integrations; the manager can't change it). Screenshot: `b11_insights` |
| B12 | What's new, fleet heartbeat | ◐ partial | `POST /api/pos/fleet/heartbeat` was seen several times in the console. Its HTTP status is not logged. No "What's new" sheet appeared during the session, so it was not checked. |
| B13 | Customer display | ◐ partial | **Store settings → Customer display**: the toggle shows a pairing code and QR (LAN address and "Screens connected on Wi-Fi: 0"). **Needs a 2nd device** to pair. Toggled back off. |
| B14 | Printers | ✅ (fallback) | Settings → Printers: "None set up". Add printer is offered. Printer settings (58/80 mm, copies) opens. Receipts show on screen with Share and Print again. Not tested: PDF/share output and image-mode print preview (no printer). Screenshot: `b14_printers_none` |
| C | Close shift, counted = Expected | ✅ | Expected Rs19,200, counted Rs19,200, "Matches exactly", Difference 0. The app then returned to the employee login. Screenshots: `c_*` |

## Bugs found

Severity is my own judgement.

### High / medium
- **B1 (High): the Sales list is incomplete and its summary is wrong.** The Transactions → Sales tab shows only POS-00038 of 37 shift transactions, with no "Load more". The "(loaded)" tiles read Rs0.00 / 0 txns while a sale is listed. This fails step A4. Home's "Net sales · Today" (Rs2,000, later Rs2,500) also doesn't match the shift (Rs18,500+). The shift was opened on **Dec 17**, so that gap is a multi-day shift, not necessarily a bug.
- **B2 (High, needs the owner to confirm the intended behaviour): gift-card sale cash isn't in the till.** Selling a Rs300 card for cash did not add Rs300 to Cash Sales or Expected cash. Expected moved only by the Rs200 cash part of the redemption sale. If a customer pays Rs300 cash for a card, the drawer will be Rs300 over versus Expected.
- **B2b (Medium, verify): cash refunds don't reduce Expected cash.** The Session report shows Refunds Rs1,500 and Cash Out Rs0. The refund screens said "Give Rs500 in cash from the drawer". Expected is opening plus cash sales, and I could not tell whether Total Sales is net of refunds. Check whether Expected nets out refunds.
- **B3 (Medium): Urdu mode reverses large amounts.** The cart bar, cart total and checkout "amount due" show `00.005sR` instead of `Rs500.00`, and the Home hero "Net sales" shows `۲sR 000,۲.00`. Smaller cards are fine. Likely a missing LTR isolate on the large Text. Screenshots: `b8_urdu_cartbar_reversed_price`, `b8_urdu_digits_home`.
- **B4 (Medium): the numeric keypad is mirrored in Urdu.** The checkout keypad reads 3 2 1 / 6 5 4 / 9 8 7. It should stay LTR. Screenshot: `b8_urdu_checkout_keypad_mirrored`.
- **B5 (Medium): many strings stay English in Urdu mode.** Section headers (Appearance, Language, Prices, REGISTER, Catalogue, Stock, Counts & movements, This shift, People, Team), "Register open", "Expected cash", "Net sales · Today", "Coupon", "Gift card", "Item 1", "item 1", "Charge Rs500.00", "Subtotal", "Clear cart", "Cancel", "Bank / Other", "Card", "Cash", "Status", "All time", "Online orders", "Prices updated … ago", "Shift open since", "manager · Register", "day 1" and the Settings values.
- **B6 (Medium-low): the Orders/Transactions header takes about 650 px.** The search field plus three full-width links leave room for about one sale card. This is what made A4 hard to use.
- **B7 (Medium-low): console layout overflow.** `RenderFlex overflowed by 34 px` in `pos_orders/widgets/pos_transactions_shimmer.dart:10`, and a later overflow of 89 px, while Orders loads.

### Low
- **B8 (Low): yellow double-underline text.** The status pill and toasts ("Offline – selling locally", "All synced", "N waiting") are missing a Material ancestor. The offline pill also overlaps the "Quick Sale" title.
- **B9 (Low-medium): slow offline-to-online recovery.** About 1 min for the 3 waiting sales to sync, and the "Offline" pill stayed for about 1 to 1.5 min after Wi-Fi returned.
- **B10 (Low): gift-card sheet.** The code isn't cleared or kept after selling, and the offline message reads "Gift cards needs…". The "Gift card" button in the cart is clipped at its bottom edge.
- **B11 (Low): receipts show "PKR 500.00" while the UI shows "Rs500.00".** The receipt also showed no tender lines (cash, gift card) on the sale-complete screen.
- **B12 (Low): truncated buttons.** "Return …" on the return screen, and "Print test …" and "Open dra…" in printer settings. "Cash Ma-nagemen-t" wraps character by character in Settings.
- **B13 (Low): `403 POS_PIN_REQUIRED` on `GET /api/pos/team/me/:id`** right after login (console noise).
- **B14 (Low): Settings → "Today's Sales" shows Rs18,500, the whole shift total.**
- **B15 (Low): after "Close shift" the app goes to the employee login.** It is unclear whether that's intended. The Urdu-digit option also stays on after switching back to English.

## Console
- **Errors:** `403 POS_PIN_REQUIRED` (teamMe), two RenderFlex overflows (B7), and `Dio Error: null` lines only during the deliberate offline periods (expected).
- **Console log:** `flutter run` stopped writing to the log after the shift closed.
- **Not committed:** I did not stage the iOS Podfile or any source change. This report and the screenshots are the only changes.

## Not tested / needs the user
- A3 push and tap-to-open (a new website order).
- B13 pairing (a second device).
- Weighed-product flows (B9 rest) and the PO / e-mail (B11 rest), which need catalog and supplier data.
- Print image-mode preview (no printer).

---

# Re-check after FIX-8 / FIX-9 (login pass)

Build: FIX-9 debug APK, Android device (720x1600), Jami store, manager signed in, register open since 15:12. Screenshots: `device_test_recheck_2026-12-24/` (`en_*` English, `ur_*` Urdu). The screenshots with the login screen, keyboard suggestions and phone home screen were deleted. No PIN or password was typed. The shift was never closed (close dialog cancelled). The full flutter suite was re-run: **2653 tests, all passed**.

## Test data created (Jami store, through the app)
| Item | Result |
|---|---|
| Weighed product (sold per kg) + scale-label rule | **Not possible in the app.** New product has no "sold by weight" toggle (see N1). No scale rule was created (defaults 21 price / 22 weight exist). No owner sign-in was needed for anything. |
| Supplier | Created as **"Test Supplierv3"** (typo, `adb input` put the lead-time "3" into the name; lead time not saved). Not linked to a weighed product (none exists). |
| Draft PO | **PO-000001**, Draft, Rs300.00, 1 line (POS Product x1 @ 300), made from Stock → Suppliers & receiving → Purchase orders. |
| Gift card | **GC58EE-63D28B**, Rs300.00, sold for cash. |
| Cash sale | POS-00045, Rs500, tendered Rs600, change Rs100 (receipt ATWY-000039). |

## Results a–g
| # | Check | Result |
|---|---|---|
| a | Sales list paging + `[sales-list]` diagnostics | **Pass (store-wide).** This shift had only 1 sale, so the in-shift list can't reach 21+. Using the Register filter (store-wide, no session id) the list paged 20 + 20 + 5 = **45**, down to POS-00001. Log below. The old "stops at 1 of 37" behaviour was not reproduced, but it was not re-testable in a shift with that many sales. |
| b | Gift card cash in "Gift cards sold (cash)" and Expected | **Pass.** Session Report and Home: Opening 500, Cash sales 0, **Gift cards sold (cash) Rs300**, Expected **Rs800**. After the Rs500 cash sale Expected on Home was Rs1,300 (800 + 500; change given not counted). |
| c | Close-dialog breakdown (cancelled) | **Pass.** Opening 500 / Cash Sales 0 / Gift cards sold (cash) 300 / Cash In 0 / Cash Out 0 / Expected 800. Cancelled, shift still open. |
| d | Weighed sale 0.750 kg + part return by weight | **Blocked.** No weighed product can be created in the app (N1). Not tested. |
| e | Draft PO for the new supplier from Insights | **Partly.** Insights (More → Insights) only shows "Best sellers: POS Product x42"; there are no reorder suggestions, so no PO can start from Insights on this data. The draft PO was made from Purchase orders instead (PO-000001). |
| f1 | Offline pill overlapping "Quick Sale" | **Reproduced.** With Wi-Fi and data off the amber "Offline – selling locally" pill sits on top of the "Quick Sale" title (`en_offline_pill.png`). Network re-enabled afterwards. |
| f2 | Clipped "Gift card" chip in the cart | **Reproduced**, in English and Urdu: the chip's bottom edge is cut off (`en_cart.png`, `ur_cart.png`). |
| g | Receipt tender lines on sale-complete | **Pass with notes.** After scrolling the receipt preview the lines "Cash PKR 500.00" and "Change PKR 100.00" appear (`en_complete_tender.png`). See N5, N6. |

### `[sales-list]` log lines (from `adb logcat -s flutter`)
```
→ page=1 session=6b2cf010… store=6a9ff222… employee=null register=null … storeWide=false
← page=1 count=1 total=1 totalPages=1 hasMore=false first=6b2d0169… last=6b2d0169…
→ page=1 session=null store=6a9ff222… employee=null register=6aa0f820… storeWide=true
← page=1 count=20 total=45 totalPages=3 hasMore=true first=6b2d0169b25b7fe401399754 last=6b2b6b78344d821248fd99cb
→ page=2 session=null … storeWide=true
← page=2 count=20 total=45 totalPages=3 hasMore=true first=6b2b6b6d344d821248fd99b9 last=6b2a4a143b2d995f2b67b884
→ page=3 session=null … storeWide=true
← page=3 count=5 total=45 totalPages=3 hasMore=false first=6b2a4a0a3b2d995f2b67b875 last=6b1900344b462cf5ca4b6b6b
```
The summary tile reads "Sales (loaded) Rs9,000.00 · 18 txns · 20 of 45 loaded" after page 1, so it labels itself correctly.

## Screenshots compared with the earlier ones
- **More:** now an equal 2-column tile grid, labels fit (earlier: uneven). Good.
- **Orders:** the header is compact (search + Return / Exchange button + one chip row); the first sale card is visible without scrolling (earlier a4: about 650 px header, one card). Good. Nit: the search hint is truncated to "Receip…".
- **Urdu large amounts:** amounts now read `Rs500.00` / `Rs3,000.00` correctly (earlier b8: `00.005sR`). The checkout keypad stays 1 2 3 / 4 5 6 / 7 8 9 (earlier mirrored). Good.
- **Urdu strings:** much improved, but still English in places (N3).
- **Home:** "Expected cash (so far)" wraps onto two lines in English; fine.

## New bugs / findings (nothing fixed yet)
- **N1 (Medium): no way to create a weighed product in the app.** The New product form has no "sold by weight" toggle, so weighed sales and by-weight returns can't be set up or tested from the app (flag is API/web only). Needs a decision: add the toggle, or document web-only.
- **N2 (Medium): offline pill still overlaps the "Quick Sale" title** (B8 not fixed). Cart "Gift card" chip still clipped (B10 not fixed).
- **N3 (Medium): untranslated strings in Urdu** that the l10n guard did not catch: Home "No shift today or tomorrow"; Orders status badge "Completed"; Sell "Prices updated N min ago", the "All" category chip; Cart "Subtotal"; Checkout "Cash", "Card", "Raast QR", "Raast QR: Business verification required" (only "QR:" shown in Urdu mode), "Enter full amount"; dialog "Cancel" (clear-cart dialog); Settings "System", "Prices", "REGISTER", the "Register" value. Also: "1 day" renders as "day 1" and time reads "PM 4:26" (word order).
- **N4 (Low): New PO "Add a product" sheet overflows** ("BOTTOM OVERFLOWED BY 45 PIXELS") when the keyboard opens. The PO cost label reads "Unit cost (PKR)" while the UI uses Rs.
- **N5 (Low): the receipt still shows "PKR 500.00"** on the sale-complete screen while the rest of the app shows "Rs500.00" (the `formatAscii` change applies to printed receipts, not to this on-screen preview).
- **N6 (Low): the sale-complete receipt preview is a fixed-height box** that clips its lines ("1 x PKR 500.00", Total) until you scroll inside it; the tender lines are below the fold. Also the tender line "Cash PKR 500.00" is the amount applied; the Rs600 tendered is not shown (only Change).
- **N7 (Low): receipt number mismatch.** The sale-complete screen says "Receipt ATWY-000039" but Orders lists the same sale as POS-00045.
- **N8 (Low): gift-card sheet has no cash/card choice** (always cash), and "Gift card" in the sale-complete flow gives no tender line for it.
- **N9 (Observation): cold start auto sign-in.** After relaunch the app showed the employee login with PIN dots filling and a spinner, then signed in by itself after about 10 s without any input. Please confirm this PIN-session restore is intended.
- **N10 (Cosmetic): supplier name typo "Test Supplierv3"** and no lead time (caused by the `adb input` quirk, not an app bug).
- **N11 (Nit): the language sheet's "Urdu digits" checkbox** was toggled by an accidental tap and is off again (default). No bug.

## Left as found
App signed in, register open, English language, on More. Cart cleared. Wi-Fi and mobile data re-enabled. Test data above remains on the Jami store (PO-000001 draft, gift card Rs300, one extra Rs500 sale).

## Simulator check 2026-12-28 (iPhone 17 Pro Max simulator, prod API, Jami store, debug build)

No real phone was available, so everything below ran on the iOS simulator. All PINs were typed by the owner.

### N9 (PIN gate)
- **Cold start after install** (keychain kept): PIN screen, email empty, no sign-in for 70 s. Pass.
- **`simctl terminate` + relaunch:** PIN screen. Pass.
- **Idle auto-lock:** after 5.5 min idle the lock overlay showed ("Locked – … enter your PIN to continue. Your cart and unsynced sales are kept."). Pass.
- **Short background/foreground (~10 s):** resumes without a PIN (within the timeout, by design).
- **Root cause:** no code path signs in without a typed email plus 4 PIN digits. The sign-in seen on the phone was a real `POST /api/pos/pin-login`. The real gap was that the stored employee JWT survived a cold start and was sent as `x-pos-employee-token`, so a killed app kept acting as the previous employee at API level. Fix: `warmCache()` locks and deletes the token. Covered by `fix10_cold_start_test` and `shared_device_security_test`.
- **Role finding:** More → Business → "Products & pricing" is visible and works for a manager (gated by `canManage`). Cashiers don't see it. Hiding it for cashiers is correct.

### Weighed product, N7, receipt
- Created "Test Weighed Tomatoes" (Rs200/kg). **Bug found and fixed:** the backend `createProduct` dropped `soldByWeight`. Fixed in W-FIX-10b.
- 0.750 kg sale = Rs150.00. Receipt shows "0.750 kg", "Rs" everywhere, no clipping. Part return of 0.250 kg = Rs50.00 (CN-000004), badge "Partial return". Sale detail and receipt preview are complete.
- N7: card shows `POS-00046` / `Receipt IIT75-000001`. Search finds either number. Sale detail shows "Original no.".

### Urdu
Dates and times are in the right word order. Badges, "N لین دین", "ذیلی کل", Cash/Card/Raast QR and the Gift card chip are OK. Switched back to English afterwards.

### Insights
The "No reorder suggestions…" note shows. A real suggestion list was not exercised (covered by unit tests).

### Offline PIN login (W-FIX-10b)
- Online sign-in stored the verifier. The build was then pointed at an unreachable API (`127.0.0.1:9`), killed and relaunched. The PIN screen showed the "Offline – selling locally" pill. After the owner typed email and PIN, `pin-login` failed with `reach=down` and the app fell back to the local verifier. It resumed on Home with the shift open. The dashboard says "Manager PIN needed" (session capped to cashier, as designed).
- Server re-validates on sync: the proof is capped to cashier, valid for 36 h, and checked against active status and pinVersion. An invalid proof parks the sale (`offline_login_invalid`).

### Bugs / polish still open
- Insights shows the weighed product as "×0" best seller and "19 / 780 days of stock" (server rounds the weighed qty).
- Sale-complete receipt panel has a blank gap between the item and Subtotal.
- Untranslated in Urdu: Settings "RECEIPT" header, "Not set", cart "Discount (Rs)".
- The "Offline – selling locally" pill appeared once while the API was reachable and stayed. Cause not investigated.
- New catalog products only appear after a background/foreground resume.
- Not verified on the simulator: New PO "Add a product" sheet with a soft keyboard (hardware keyboard only; widget-tested).

### Still needs the real Android phone
Profile-mode N9, Sunmi/iMin hardware, printers, push notifications, real network drops.

### Simulator check 2026-12-28 — round 2 (W-FIX-10c, on the iPhone 17 Pro Max simulator, prod API after deploy)

- **Cause of "Manager PIN needed" on a real manager:** the daily report crashed while parsing a top product whose quantity was fractional (0.75 kg weighed), and the repository returned `null`, which the Home screen read as "needs a manager PIN". Now only a real `403 POS_PIN_REQUIRED` gives that message; any other failure shows "Couldn't load the report" (details logged in debug only).
- **Decimal quantities (weighed items):** the server sums weighed quantity exactly (3 decimals) and stamps `unit: 'kg'` on top products, insights (best sellers, slow movers, dead stock, reorder, margin alerts) and the product report. Stock changes for kg items stay exact (10 − 0.3 − 0.4 = 9.3). The app parses every quantity as `num`, shows weighed quantities as "0.750 kg" and whole units as "3". Entry steppers (PO form, receiving, stock count) are still whole-number on the till; the server accepts up to 3 decimals for kg items only.
- **Verified on the simulator:** Home shows Net sales Rs220.00 / 2 orders / refunds Rs50.00 (no PIN note); the sell grid tile shows stock "19.5" and an in-cart badge "0.600 kg" (two 0.300 kg adds sum exactly); 0.600 kg sale = Rs120.00; the sale-complete receipt is compact (no blank gap) and shows "0.600 kg"; Insights shows "Test Weighed Tomatoes ×1.350 kg" (0.750 + 0.600) and slow mover "18.900 kg" (no ×0); idle auto-lock → PIN screen after ~5 min, unlock returns to the same screen; More → Products & pricing visible and opens for the manager.
- **Offline PIN login:** killed the app with the API unreachable, relaunched, the owner typed email and PIN: `pin-login` failed (`reach=down`), the app fell back to the saved verifier and resumed on Home with the open shift ("Signed in offline"); the dashboard shows "Manager PIN needed" because an offline session is capped to cashier.
- **Status pill:** one failed catalogue page no longer flips the pill to "Offline – selling locally" while the server answers its probe (a real probe now decides).
- **Not possible on the simulator:** a soft keyboard (hardware keyboard only; no accessibility permission to toggle it) — the New PO "Add a product" sheet keeps its widget test. A real reorder suggestion list needs a product with a reorder point (covered by server + app unit tests).

### W-FIX-10d (weighed items end to end)

- **Decimal kg entry on the till:** PO create/edit, receiving, stock count, stock adjust and supplier returns use a decimal input for kg items (type up to 3 decimals, kg / g toggle, ±0.1 kg steps). Unit items keep whole-number steppers. Editing a PO with kg quantities no longer rounds them (the old `ordered.round()` is gone). The server now states `soldByWeight` on inventory rows, PO lines and count lines so the till knows which input to show.
- **Server paths that rejected fractions:** write-off, stock transfers (ship, receive, cancel) and supplier returns accept up to 3 decimals for kg items and keep refusing fractions for unit items. Counters stay exact (10 − 0.3 − 0.4 = 9.3). Covered by `inventory.integration.spec.ts` (run against a replica-set Mongo) and `qty.util.spec.ts`.
- **Receipts:** a weighed line reads "0.600 kg × Rs200.00/kg = Rs120.00" online and offline (thermal, PDF, screen), never "1 × Rs120.00".
- **Home offline:** when the till is offline or the session is an offline-PIN session, the hero says "Reports need an internet connection", not "Manager PIN needed".
- Not checked on a device: the soft keyboard on the kg field (see `REAL_DEVICE_CHECKLIST.md`).
- Supplier-return entry decides "kg line" from the receipt quantity having a fraction (the receipt line carries no flag): a kg receipt of an exact whole number returns in whole kg only.
