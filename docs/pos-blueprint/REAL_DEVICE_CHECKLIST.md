# Real device checklist (Android phone and POS hardware)

What the iOS simulator and the unit tests **cannot** prove. Run this once on a real Android phone (and a Sunmi or iMin till if you have one) before calling the app finished. Each line has an expected result. Tick it, or write what you saw.

**Setup**
- A phone with a real SIM or Wi-Fi you can switch off, and the test store ("Jami store"). Never use a real customer's store.
- Build: `flutter build apk --profile --dart-define-from-file=config/env/prod.json` for the profile-mode section, a normal release/debug APK for the rest. No AAB.
- Have a second phone or tablet for the customer display and for placing a website order.
- Keep a stopwatch or the phone clock handy: several checks are about timing.

---

## 1. Profile-mode PIN gate (N9)

Profile mode is the closest thing to a release build you can still watch.

| # | Do this | Expect | OK |
|---|---------|--------|----|
| 1.1 | Install the profile APK, sign in with email + PIN, open a shift. Force-stop the app, open it again. | PIN screen. The email stays empty or remembered, **no** automatic sign-in, not even after 60 s. | ☐ |
| 1.2 | Swipe the app away from recents, wait 2 minutes, open it. | PIN screen again, never the previous employee's Home. | ☐ |
| 1.3 | Sign in, press Home, wait 10 s, come back. | Back in the app, no PIN (inside the lock time). | ☐ |
| 1.4 | Sign in, leave the app idle for 5 min 30 s (screen on). | Lock overlay "Locked, enter your PIN". Cart and unsynced sales are kept. After the PIN, the **same screen** is shown. | ☐ |
| 1.5 | Sign in, lock the phone with the power button for 6 min, unlock. | Lock overlay (the app locks on background). Right PIN unlocks. Wrong PIN 5 times gives the lockout message. | ☐ |
| 1.6 | Watch `adb logcat` while doing 1.1 (`adb logcat \| grep -i "pin-login"`). | No `pin-login` request is sent until you type the PIN. | ☐ |

## 2. Real network drops

Use airplane mode, then Wi-Fi off with mobile data on, then a router with the cable pulled (Wi-Fi connected but no internet). The third case is the one that fools a phone.

| # | Do this | Expect | OK |
|---|---------|--------|----|
| 2.1 | Airplane mode on, ring up 3 sales (cash). | Each sale completes at once with a receipt. Header says offline / "n waiting". | ☐ |
| 2.2 | Airplane mode off. | Within about 1 minute the queue drains, the pill reads "All synced". Sale numbers on the receipt and in Orders match. | ☐ |
| 2.3 | Wi-Fi connected, router internet unplugged. | The pill turns offline within about 30 s (a probe decides, not the Wi-Fi icon). Sales still work. | ☐ |
| 2.4 | Plug the internet back. | The pill goes back online without restarting the app. | ☐ |
| 2.5 | Leave the till online for 5 minutes with the screen on. | The pill never flickers to Offline (one slow catalogue page must not flip it). | ☐ |
| 2.6 | Offline, open **Home** as a manager. | Hero says **"Reports need an internet connection"**, not "Manager PIN needed". | ☐ |
| 2.7 | Offline, kill and reopen the app, sign in with the PIN (offline PIN login). | "Signed in offline", Home opens with the open shift. Reports say "Reports need an internet connection". Once the network returns the app locks once and asks for the PIN again. | ☐ |
| 2.8 | Switch the network off in the middle of pressing Charge. | The sale is either completed offline or not taken at all. Never twice. Check Orders and the shift total. | ☐ |
| 2.9 | Switch the network on and off every ~5 s for a minute while selling. | No duplicate sales after sync. Count the receipts against the server's Orders list. | ☐ |

## 3. Weighed items on the phone

| # | Do this | Expect | OK |
|---|---------|--------|----|
| 3.1 | Sell 0.600 kg of a Rs200/kg item. | Total Rs120.00. Receipt line reads **"0.600 kg × Rs200.00/kg = Rs120.00"**, on screen, in the PDF and on the paper. | ☐ |
| 3.2 | Same sale with airplane mode on. | The same receipt line (not "1 × Rs120.00"). The provisional receipt number is shown. | ☐ |
| 3.3 | New PO with a kg item: type 0.75, switch to g (type 750), use +0.1 / −0.1. | Quantity is exact (0.1 + 0.2 shows 0.3). A 4th decimal cannot be typed. Save, reopen: still 0.750 kg, not 1. | ☐ |
| 3.4 | Receive that PO: 0.6 good, 0.15 damaged. | Totals 0.750 kg. Stock rises by exactly 0.6. | ☐ |
| 3.5 | Stock count a kg item with 1.25. Finish. | Variance is posted as a decimal. | ☐ |
| 3.6 | Adjust stock of a kg item: Remove 0.3, then Add 0.4. | Preview reads "from 9.300 kg to 9.700 kg"; no drift (never 9.299999). | ☐ |
| 3.7 | Soft keyboard on the New PO "Add a product" sheet and the kg field. | Keyboard does not hide the Save button; the decimal field takes digits and a dot. (Not testable on the simulator.) | ☐ |
| 3.8 | Scale barcode label (prefix 22 weight / 21 price) with a hardware scanner or the camera. | Item added with the label weight. | ☐ |

## 4. Printers

Test each printer you own. Note the model and the connection.

| # | Do this | Expect | OK |
|---|---------|--------|----|
| 4.1 | Settings → Printers → Add: Bluetooth thermal 58 mm. Print a test page. | Prints; no garbled text; the cut/feed is clean. | ☐ |
| 4.2 | Same for 80 mm (and a LAN/Wi-Fi printer if you have one). | Same. Columns line up at 80 mm (about 48 characters). | ☐ |
| 4.3 | Print a real receipt (sale with a discount, tax, a weighed line, a cash payment with change). | Every line present; the weighed line fits; the QR is scannable; Rs amounts read "Rs120.00" (not "PKR"). | ☐ |
| 4.4 | Urdu mode, print a receipt. | Urdu text is rasterised (image mode), not question marks. | ☐ |
| 4.5 | Turn the printer off, press Print. | A clear error and an offer to share or save the PDF. The sale is not lost. | ☐ |
| 4.6 | Turn it back on, print again. | Prints. No duplicate copies. | ☐ |
| 4.7 | Cash drawer kick (RJ11 on the printer), if you have a drawer. | Drawer opens on a cash sale, not on a card sale. | ☐ |
| 4.8 | Labels: print a 50 × 25 mm label with a barcode. | The barcode scans with a handheld scanner. | ☐ |
| 4.9 | Share / save the receipt as a PDF. | The PDF opens; the weighed line is correct. | ☐ |

## 5. Sunmi / iMin built-in hardware

| # | Do this | Expect | OK |
|---|---------|--------|----|
| 5.1 | Open the app on the Sunmi/iMin till. Settings → Printers. | The built-in printer is offered (vendor transport). | ☐ |
| 5.2 | Print a test page and a real receipt. | Prints on the built-in printer at the right width. | ☐ |
| 5.3 | The built-in scanner key (if present). | A scan adds the item. | ☐ |
| 5.4 | Second screen (Sunmi D-series): Customer display. | The customer screen shows the cart. | ☐ |
| 5.5 | Run the app for 30 min with the screen on, selling every few minutes. | No crash, no thermal throttle, no memory growth you can see in `adb shell dumpsys meminfo`. | ☐ |

## 6. Push notifications

| # | Do this | Expect | OK |
|---|---------|--------|----|
| 6.1 | First launch on Android 13+: the notification permission prompt. | Prompt shown once; allowing it works; denying it does not break the app. | ☐ |
| 6.2 | From a second device, place a website order for the test store. | A push arrives within a few seconds with the app in the background. | ☐ |
| 6.3 | Tap the push. | The app opens on that online order. | ☐ |
| 6.4 | Same with the app closed (swiped away), and again with the phone locked. | Push arrives; tap opens the order (after the PIN if the till was locked). | ☐ |
| 6.5 | Same with the app in the foreground. | An in-app alert or the orders badge updates (no duplicate system push). | ☐ |
| 6.6 | Turn the network off, place the order, turn it on. | The push arrives when the phone reconnects. | ☐ |
| 6.7 | Settings → turn push off. Place an order. | No push. Turn it on again, push returns. | ☐ |

## 7. Other things only a real phone shows

| # | Do this | Expect | OK |
|---|---------|--------|----|
| 7.1 | Rotate the phone on Sell, Cart and Receive. | No overflow, no lost cart. | ☐ |
| 7.2 | Font size set to the largest in Android settings. | Text is capped at 1.3×; nothing is cut off on the kg input row. | ☐ |
| 7.3 | Customer display pairing with a second device on the same Wi-Fi. | The code/QR pairs; the cart mirrors; unplugging Wi-Fi shows a clear state. | ☐ |
| 7.4 | Camera barcode scan in dim light. | Scans, or the "type it" fallback is reachable. | ☐ |
| 7.5 | Battery saver on, app in the background 10 min, then sell. | The app resumes with the PIN lock; the queue still syncs. | ☐ |
| 7.6 | Back button on every screen, including the PIN overlay. | Never exits with an unsynced sale hidden; never bypasses the lock. | ☐ |
| 7.7 | Install the new build over the old one (do not uninstall). | The queue, the open shift and the settings survive. | ☐ |

---

## When something fails

Note: the screen, the exact steps, the time, the phone model and Android version, and `adb logcat -d > log.txt` right after. Do not paste PINs, the email or tokens into any ticket. Delete any screenshot that shows the login screen.
