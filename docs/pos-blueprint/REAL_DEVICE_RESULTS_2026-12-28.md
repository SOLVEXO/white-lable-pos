# Real-device results — 2026-12-28

Run of `REAL_DEVICE_CHECKLIST.md` on a real Android phone. **Nothing was fixed in this round** (per the brief): this is a findings report only.

| | |
|---|---|
| Device | NIC-LX2 (HMD/Nokia), Android 15, 720×1604, package `com.solvexo.solvexo_pos` |
| App | `pos` `main` @ `c0a0fed` — PROFILE build for security/speed, DEBUG build for the rest (installed over it, data kept) |
| API | production `https://api.solvexo.store`, `/health/version` = `6b02c11f2e62a7da6969c50496e8c9d09c07af94` = latest API merge ✅; `/health/live`, `/health/ready`, `/api/pos/capabilities` OK |
| Store | Jami test store only. Small cash, test products (POS Product, Test Weighed Tomatoes). No card/Raast, no deletes, no store/payment/KYB settings changed. |
| Flutter suite (before starting) | **2721 passed, 0 failed** on `main` c0a0fed |
| Screenshots | `real_device_2026-12-28/` (status bar cropped; employee name / email / contact names redacted or not kept) |

Legend: ✅ pass · ❌ fail/blocked · ⏸ pending (needs something only the owner can do) · ➖ skipped

## 1. Security (profile build)

| Check | Result |
|---|---|
| Cold start → PIN screen, email field empty, no auto sign-in after 65 s, 0 `pin-login` lines in logcat | ✅ `s1_cold.png` |
| Force-stop + relaunch → PIN screen | ✅ `s1_killed.png` |
| Swipe away from recents (instead of force-stop) | ➖ force-stop used; not run separately |
| Background 12 s → resume with no PIN (inside auto-lock window) | ✅ |
| Idle past auto-lock (5 min, measured 5 min 36 s) → "Locked" overlay, cart and unsynced sales kept | ✅ |

## 2. Speed — Charge → receipt (profile build, screenrecord frame analysis, cash sale of POS Product, Exact)

| Run | n | Median | Range |
|---|---|---|---|
| Online | 10 | **850 ms** | 815–931 ms |
| Truly offline (Wi-Fi + mobile data off) | 5 | **851 ms** | 815–914 ms |

✅ Offline is as fast as online (sale is local-first). A third batch run with only airplane-mode toggled via `cmd connectivity` left Wi-Fi up and was effectively online (median 848 ms) — not counted as offline. 35 cash sales of Rs500 were made for these runs.

## 3. Real network drops

| Check | Result |
|---|---|
| Wi-Fi off → on: Offline pill clears | ✅ 7.9 s / 6.6 s after re-enable, then "All synced". Queue drained; More badge, stock and totals reconciled (37 sales / Rs17,720 at that point), no duplicates or losses. `off4.png` |
| Airplane / cut during a sync | ✅ (idempotency) four attempts never landed mid-batch; queue stayed at 6. After restore the server already had all 6 while the till showed a blue "6 waiting" for ~20 s, then cleared. No duplicates. |
| Mobile data only | ❌ **blocked by the SIM, not the app**: Zong SIM attaches (LTE) but `ping 8.8.8.8` = 100 % loss. App correctly showed "Offline · 1 waiting". Needs a SIM with working data. |
| Airplane + app restart + offline PIN login | ✅ offline PIN login works; Home shows the offline banner and "Reports need an internet connection". `op1.png`, `op2.png` |
| Recovery back to "All synced" | ✅ ~7–8 s for the pill; ~20 s for the "N waiting" chip to clear. On reconnect the till locked once and asked for the PIN. |

## 4. Weighed items on the phone (debug build)

| Check | Result |
|---|---|
| kg field with the real soft keyboard: 0.750 kg → Rs150.00 | ✅ `w1`–`w4.png`. Number pad appears with 0 and "." keys. |
| Receipt line | ✅ `0.750 kg × Rs200.00/kg = Rs150.00` (ATWY-000075 / POS-00083) `w5.png` |
| Part return by weight (0.250 kg) | ✅ Return recorded Rs50.00 (= 0.25 × 200), credit note CN-000005 `r5.png`; the sale then shows "0.250 kg refunded" and "Partial refund −Rs50.00" `rc1.png` |
| Exchange with a weighed line (return 0.100 kg + 1 POS Product) | ✅ Coming back Rs20.00, New Rs500.00, customer pays Rs480.00; CN-000006 + INV-000084 `ex5.png`, `ex7.png` |
| Decimal PO / receive (Receive stock, no PO) with 0.6 good / 0.15 damaged | ✅ GRN-000001, "0.6 good · 0.15 damaged", total Rs90.00 (0.75 × Rs120) `po10.png`. See bug B-5 about the field showing "00.6" and the on-hand figure. |
| Decimal stock count | ❌ **not run**: the open count session contains only POS Product (it was started before the weighed product existed) and "Tomatoes" returns "That item is not on this count". Starting a new one means cancelling the existing count = deleting data, which the brief forbids. Needs a decision from the owner. |
| Stock adjust ± kg | ➖ not run (stock-activity ledger and adjustments sit behind the owner password, see below) |
| Stock movement ledger check | ❌ not run: needs the **owner password** (Owner access screen). Per the brief I stopped at the password prompt. |

## 5. Printers (POSPRO DT-150LP, Bluetooth, 2"×1")

| Check | Result |
|---|---|
| Pair / add printer | ⚠ The printer was already bonded in Android. Adding it in the app needed Bluetooth to be switched on (it was off) and two runtime permissions that had never been granted — see bug B-2. After granting `BLUETOOTH_CONNECT`/`BLUETOOTH_SCAN` with adb, DT-150LP appeared; POSPRO label (TSPL), image mode, 2×1 in, 203 dpi, X −3.5 mm preset. |
| Alignment label (equal margins) | ❌ **blocked**: "Couldn't reach the printer (DT-150LP). Check that it is on, has paper and is in range." (twice, 20 s apart). The printer is almost certainly switched off / out of range; I can't power it on. `pr14.png` shows the (good) error message. The printer was **not** saved. |
| Product label for Test Weighed Tomatoes | ⏸ pending a powered-on printer |
| Scan that label in Sell, confirm it adds the right item | ⏸ pending (depends on the label above) |
| Receipt print with no printer set up | ✅ clear warning "No printer set up. Go to Settings → Receipt Printer." |
| Receipt PDF / share fallback | ✅ Android share sheet opens with the PDF (see B-8 about the file name) |

## 6. Push (COD courier order)

⏸ **Pending the owner.** Prepared on the phone: signed in, register open, notifications permission granted, `✅ push token registered (HTTP 201)` at 15:14:20. Needs: place a COD courier order on the website; then check foreground + background arrival and tap-to-open. "Online orders (1)" already exists from earlier.

## 7. Remaining checklist items

| Check | Result |
|---|---|
| Urdu on the phone | ✅ RTL layout, bottom nav mirrored, amounts stay `Rs500.00` / `Rs1,800.00` (not reversed), soft keypad not mirrored. `ur2`–`ur5.png`. Untranslated: see B-9. There is also an "Urdu digits (۰۱۲۳)" toggle (default off) in the language sheet; not tested. |
| Orders / More layout at 720 px | ✅ More is clean (`mo1.png`). ⚠ Orders header is crowded — see B-7. |
| Gift card — sell/activate Rs100 cash | ✅ card GC1365-303122, "Card ready … balance Rs100.00" `gc4.png` |
| Gift card — balance check | ✅ Rs100.00 → after paying Rs20 → **Rs80.00** `gc6.png`, `gb1.png` |
| Gift card — pay a sale (0.100 kg = Rs20) | ✅ POS-00085, tender goes through the Bank/Other row with reference `GC:GC1365-303122` `gp6.png`, `gp7.png` |
| Exchange | ✅ see section 4 |
| Shift close with Difference 0 | ✅ Opening 500 + Cash sales 18,900 − Refunds 100 + Gift cards sold 400 = Expected **Rs19,700.00**; counted 19,700 → "Matches exactly" `sg4.png`, `sg5.png`. Next open-register screen shows "Last close … Matched". |

## 8. Sunmi / iMin built-in printers

➖ **pending hardware** — no Sunmi/iMin device available. The Add-printer sheet correctly says "This device has no built-in Sunmi or iMin printer".

## Bugs and observations (nothing fixed)

| # | Severity | Where | What |
|---|---|---|---|
| B-1 | Low–Medium | Home after unlock-on-reconnect | After the till re-locked on reconnect and was unlocked with the PIN, Home showed "Couldn't load your numbers" until "Try again" was tapped. No automatic reload. `op4.png` |
| B-2 | **Medium** | Settings → Printers → Add → Bluetooth | The app never asks for the Bluetooth runtime permissions (`BLUETOOTH_CONNECT`/`SCAN` were `granted=false`, no system prompt). The search spinner just spins forever, with no "permission needed" message or settings shortcut. A shop owner can't add a Bluetooth printer from a fresh install. Also Bluetooth being off gives no hint. `pr6.png` |
| B-3 | Low | Add-printer → Bluetooth list | Lists every bonded device (AirPods, laptops, etc.), not only printers. (Screenshot not kept — contains personal device names.) |
| B-4 | Low | Receive stock → "Add a product" sheet | With the keyboard open the sheet overflows ("BOTTOM OVERFLOWED BY 45 PIXELS") and the results list collapses to zero height; results only appear after the keyboard is dismissed. Debug banner visible, so release builds would show it as clipped content. `po4.png` |
| B-5 | Low | Receive stock, kg field + on-hand | (a) Replacing the default "1" with 0.6 left "00.6" in the field (value parses as 0.6, cosmetic). (b) **Please verify:** on-hand went 18.4 → 19.15 after receiving 0.6 good + 0.15 damaged (+0.75); if the damaged 0.15 is meant to stay out of sellable stock this is a bug (+0.6 expected). I couldn't read the movement ledger (owner password) to settle it. Also the Sell tile showed 19.15 right after the exchange return (+0.1), then 19.25 after the gift-card sale (−0.1) — the grid looks one refresh behind. |
| B-6 | Low | Payment sheet | The "Change due Rs0.00" row is clipped behind the Charge button at this size. `w4.png` |
| B-7 | Low–Medium | Orders / Transactions at 720 px | The filter row is cut off, the summary tiles are crowded, and "20 of 39 load…" is truncated. `r1.png` |
| B-8 | Low | Receipt PDF share | File name is a UUID fragment (`2a6-11f2-9773-35c2e66a7afc.pdf`), not the receipt number. |
| B-9 | Low | Urdu | Untranslated section headers "Catalogue" and "Counts & movements" in Stock; "System" in Appearance. `ur3.png` |
| B-10 | Low | Employee login (offline) | The Offline pill overlaps the logo. |
| B-11 | Low | Settings screen | No bottom nav and the last rows sit under the Android nav bar; error text at the bottom of Add-printer is cut off by the nav bar until scrolled (`pr12`). |
| B-12 | Low | Console | `❌ onlineOrders DioException: 403 POS_PIN_REQUIRED` at 15:13:47, immediately after Close Shift ended the PIN session: the online-orders poll keeps firing after the session ends. Only console error seen in the whole run; no crashes (`logcat -b crash` empty). |
| B-13 | Cosmetic | Home offline | The hero headline wraps to two lines for "Reports need an internet connection". Home stats while offline don't include queued sales (expected). |
| Known | — | CI | GitHub "Deploy solvexo-api" still fails with an SSH timeout to the VPS (production is on Railway; not touched). |

No S1/crash-level bugs found. Money, stock and sync were consistent in every scenario I could check.

## Needs the owner

1. **Printer:** switch the DT-150LP on (paper loaded, in range) so the alignment label, the Tomatoes label and the scan-back check can be run.
2. **Push:** place a COD courier order on the website, then I'll check foreground + background arrival and tap-to-open.
3. **Mobile-data test:** a SIM with working data (the Zong SIM has none).
4. **Owner password** if you want the stock-movement ledger checked for B-5(b).
5. **Decimal stock count:** OK to cancel the open count and start a new one that includes the weighed product?

---

## Round 3 (W-FIX-12) — results on the phone, 2026-12-28

Profile build with an in-app timing probe (probe removed before commit).

| Item | Result |
|---|---|
| Camera scan window | Scan screen shows the landscape orange box and the hint "Place the barcode inside the box" (`cam.png`). **Not physically verified**: the phone lay face-down and I can't hold a barcode. Needs you: one barcode outside the box (ignored), one inside (read + beep). |
| Tomatoes label scan | Typing `2200101000000` opens the Weight sheet ("Rs200.00 per kg", empty field, Add disabled). It asks for the weight and never adds 0 or 1 kg. |
| Bluetooth "Nearby devices" prompt | System dialog appears when adding a printer. Deny → "Bluetooth permission needed" + Allow. Second deny → "Bluetooth permission is off" + Open Settings (fixed this round: Android reports a double denial as plain denied). After granting, the list shows only the DT-150LP + "Show all devices (5)" (`bt_filter.png`). Reconnect and printing: **not done** (needs you for paper). |
| Settings bottom bar | Visible, More highlighted, last rows clear the Android nav bar. |
| Change due above Charge | **Not viewed on the device this round**; covered by a widget test only. |
| Stock on hand row tap | Failed with "Could not load stock details" for a PIN session. Fixed: opens from the local catalogue. |
| Tomatoes stock | Stock count to 20.000 kg finished ("1 item adjusted", +0.95). Raw on-hand is 20.000 kg. The Sell grid shows 19.85 because 0.15 kg is in the damaged bucket (sellable = stock − damaged). Grid refreshed immediately after the count. |

### Speed (Charge → receipt first frame)
Method: a temporary in-app stopwatch from the Charge `onPressed` to the first post-frame of the receipt screen (plus the 100 ms fade). Not a screen recording.

- Online, 10 cash sales: 122 138 133 128 131 152 124 118 140 139 ms. **Median ≈ 132 ms, max 152 ms.**
- Offline, 4 sales measured: 139 151 140 124 ms. **Median ≈ 140 ms, max 151 ms.** The 5th offline run didn't produce a reading (the script drifted to another tab), so this is 4 of 5.

### Not done — needs your input
- **Push (item 1):** the brief had blanks: "COD order is / is NOT in the dashboard, number …". I haven't checked FCM. Please fill it in. Also note the app's Permissions screen says "This version sends no notifications", so push may be intentionally off in this build. The "push configured yes/no" owner-only check is not built yet.
- **Labels (item 5):** the alignment and Tomatoes label results were blank, so no printer offset change and no reprint.

---

## Round 4 (W-FIX-12b) — advanced Weight sheet + push investigation

### Push: what was wrong
1. **The Permissions screen copy was stale.** Push (FCM, "New online order") has existed since L3.2 (`PushService`, token registration, `tillPush` capability). The screen still said "This version sends no notifications" and treated Notifications as "not required", so Android 13+'s notification permission was never explained. Fixed: it is a real permission row now, with copy about "New online orders".
2. **No notification channel.** Added a high-importance "New online orders" channel (created in `MainActivity`, named as FCM's default in the manifest) so pushes get a heads-up banner and sound.
3. **Production cannot send push.** New manager-PIN endpoint `GET /api/pos/push/status` (no key contents). On the phone, Settings → Notifications shows **"Push: not configured"** (`push_not_configured.png`) and **"Send test notification"** returns `400 PUSH_NOT_CONFIGURED`. So `FIREBASE_SERVICE_ACCOUNT` is missing or unreadable on the production API host. That is why no push ever arrived. The till side is fine: POST_NOTIFICATIONS is granted and the token registers (HTTP 201 on every start).
4. **Needed from you:** set `FIREBASE_SERVICE_ACCOUNT` (base64 of the service-account JSON for Firebase project `solvexo-cec1a`, the project the app is built for) on the production API host and restart. Then the status should read "Push: ready" and the test button should deliver.

New: `POST /api/pos/push/test` (manager PIN; harmless test to this till only) and the Settings → Notifications section ("ready / not configured / another Firebase project / till not registered").

Test push **not delivered**: the server cannot send, so foreground / background arrival is untested.

### Weight sheet
Presets (100 g – 5 kg; tap sets, second tap / long-press adds), kg ±1 and g ±50/±100 steppers (min 0.001 kg, max 999 kg), own keypad with kg/g toggle (750 g ↔ 0.750 kg), By amount (rounded to 1 g, exact amount shown), live "0.750 kg × Rs200.00/kg = Rs150.00" line (always left-to-right), last 3 weights per product, disabled "Read from scale" wired to `ScaleHardware`. Also opens from the return / exchange weight fields. 12 widget tests (RTL, 360×800, tablet). Not yet viewed on the phone.

### Weight sheet v2 layout (W-FIX-12c)
No scrolling on a 360×800 phone: compact product·price line → large weight display with "= Rs150.00" directly above the controls → one row (Quick weight ▾ with presets + Recent, kg|g, By amount, small scale icon) → one row of steppers (−1 kg −100 g −50 g | +50 g +100 g +1 kg) → own keypad → Cancel + Add/Update always visible. Widget tests at 360×800, 411×731 and tablets at text scale 1.3: no overflow, no Scrollable, display above the keypad, dropdown sets the weight. Phone screenshot: `weight_sheet_v2.png` (Test Weighed Tomatoes, 0.75 kg = Rs150.00).
Note: the test screenshots' status bars are now cropped (earlier kept images had notification icons in the status bar; cropped).

## Round 5 — push flow + Lock till (2026-12-29)
- Real COD courier order → push "New online order #…" posted within ~13 s on the locked-background till; tapping it opened that order. Server push log for it: `pos_online_order targeted=1 accepted=1 errors=-`.
- Lock till on the phone: lock button in the Home header (`lock_button_header.png`), overlay "Locked" with the PIN pad and "Switch user" (`lock_overlay.png`, name line redacted); the same PIN returned to the same screen.
- Landscape side rail: the destinations now scroll, so the Lock footer no longer overflows on short landscape heights (test: `lock_till_button_test.dart`, 720×360 / 800×360 / 1024×600 at text scale 1.0 and 1.3). Auto-rotate turned back on.
