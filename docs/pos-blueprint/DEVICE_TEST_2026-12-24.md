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
