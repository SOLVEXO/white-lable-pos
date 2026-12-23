
---

## Re-check on the NEW production backend (2026-12-23, phone "NIC LX2", Jami store)

| Step | Result |
|---|---|
| 2a. Wi-Fi + data off → 3 cash sales (`ATWY-000016…18`) → network on | Pill said "Offline – selling locally · 3 waiting"; after reconnect the console shows `POST /api/pos/sales/batch` (no error), the pill disappeared ("All synced"), Orders shows the sales as `POS-00019…21`. **Fixed on production.** |
| 2b. Online orders tab | Visible (segment "Sales / Online orders"). Opened it: "No online orders here — Not synced yet". The list endpoint answers **403 `POS_PIN_REQUIRED`** because the till had no employee PIN session (the app had just been restarted; PIN sessions live in memory). Not a bug in the new backend, but the screen says "Not synced yet" without saying why (see findings). |
| 2c. ONE even cash exchange (return 1 × POS Product from `POS-00020`, add 1 × POS Product) | **Not completed.** The exchange screen worked (found the sale, "Even exchange", reason sheet) but the server answered **403 "A valid employee PIN session is required to issue refunds"** — no PIN session on the till. I did not type a PIN. Nothing was changed (no refund, no stock, no shift change). Combined receipt / "Exchange credit" / shift summary therefore **not verified on the device**. |
| 2d. Push token registered | **Not seen** in this run: the app had started before the fix below, so `POST /pos/devices/me/push-token` never fired (the capability list arrived after the shell started). Fixed in `PushService` (starts again when `tillPush` appears). Needs one more app start to confirm. `FIREBASE_SERVICE_ACCOUNT` cannot be checked from here (no server access); see report. |

### Findings
1. After an app restart the till has a device token but no employee PIN session, so online orders, customer / price delta syncs, refunds and exchanges all answer 403 `POS_PIN_REQUIRED` until someone signs in with a PIN. Selling cash works without it.
2. The Online orders list shows "Not synced yet" and no hint that a PIN is needed.
3. Pressing Back one time too often from the Sell screen leaves the app (home screen) — only my own tap sequence.

### Speed — Charge → receipt on screen (PROFILE build, `flutter run --profile`, temporary `print` probe, not committed)
Measured from the Charge tap handler to the first frame of the receipt screen, cash "POS Product", Exact amount.

| Mode | n | min | median | max | all values (ms) |
|---|---|---|---|---|---|
| Online (network on) | 10 | 115 | 128 | 153 | 115 148 129 118 127 116 127 141 128 153 |
| Offline (network off) | 5 | 125 | 141 | 163 | 163 125 160 134 141 |

Target < 300 ms: **met in both modes; no change was needed.** (`completeSale` itself returns in ≈ 70 ms; the receipt's first frame follows ≈ 50 ms later.) The sale is written to the local queue first; sync, printing and the QR link load after the receipt is showing. The earlier debug-build numbers (566–1250 ms) were debug-mode overhead.

The 15 profile sales are real cash sales on the Jami store (receipts `ATWY-000019…33`), all synced.
