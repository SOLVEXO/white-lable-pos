# Printers — support matrix, setup, troubleshooting, real-device checklist

Written for: the owner / whoever sets up a till or tests on real hardware. Nothing in this file was run against a real printer; every "supported" below is what the code does and the automated tests prove with fakes. The real-device checklist at the end is how that gets confirmed.

Where to find it in the app: **Settings → Printers** (receipt, label and kitchen printers, test print) and **Print labels** (product page, after receiving stock, stock-list multi-select, after a price change). The old single "Receipt Printer" tile still exists and keeps working; it is mirrored from the new receipt printer.

---

## 1. How printing is built (one paragraph)

Three layers, each swappable: **transport** (how bytes reach the printer: Wi-Fi/LAN, Bluetooth, system print…), **language** (what the printer understands: ESC/POS, TSPL, ZPL, CPCL — each also has an *image/raster* mode that works on any printer of that language) and **role** (receipt, label, kitchen). A **printer profile** ties one transport + one language + a role + paper/label size together; several profiles can exist on one device. Labels are laid out once (`LabelLayout`) and the same layout draws the preview, the native commands, the image print and the A4 sticker sheet.

## 2. Support matrix

| Transport | Android | iOS | Notes |
|---|---|---|---|
| **Wi-Fi / LAN (IP : port, usually 9100)** | Yes | Yes | The recommended route for both receipt and label printers. iOS asks once for Local Network permission. |
| **Bluetooth Classic (paired)** | Yes | **No** | iPhones cannot connect to Classic (SPP) printers. Hidden on iOS with the reason. |
| **Bluetooth Low Energy** | **Not yet** (needs a BLE package that has not been approved) | Yes | Hidden on Android with the reason. BLE with large images is slow and untested on real hardware. |
| **USB** | **Not yet** (needs a USB-serial package, not approved) | **No** (iOS cannot) | Hidden with the reason on both. |
| **Built-in printers (Sunmi, iMin …)** | **Not yet** (vendor SDK, not approved) | n/a | Hidden with the reason. |
| **System print (AirPrint / Android print service)** | Yes | Yes | Prints a PDF: receipts as a PDF page, labels as an A4 sticker sheet. Cannot send raw TSPL/ZPL. The universal fallback. |

| Language | Native text | Image (raster) mode | Presets |
|---|---|---|---|
| ESC/POS (receipts) | Yes | Yes (needed for Urdu / any non-Latin text) | Generic 80 mm, Generic 58 mm, Epson TM, Xprinter receipt, POSPRO receipt |
| TSPL (label) | Yes | Yes | Xprinter label, **POSPRO label**, TSC |
| ZPL (label) | Yes | Yes | Zebra |
| CPCL (label) | Yes | Yes | Generic CPCL portable |

**Labels default to image mode** on every label preset. Native mode stays an option per printer, labelled "Faster, but text may differ from the preview": the printer draws the text with its own fixed-pitch font, so long names are cut where the printer cuts them. The preview in native mode shows exactly that (fixed cells, no bold, cut at the same character); in image mode the preview is the printed picture.

**Always possible, whatever the platform:** if there is no label printer, or a print fails, the user is offered the **A4 sticker sheet** (65 / 40 / 24 labels per sheet, with a start position for a half-used sheet), through the system print dialog or the share sheet.

## 3. Setting up each kind of printer

All of them start at **Settings → Printers → Add printer**: pick the role, pick the transport, pick a preset (or the generic one), then **Test** and **Save**. Nothing is saved until the last step.

### 3.1 Wi-Fi / LAN receipt printer (ESC/POS)
1. Put the printer on the same Wi-Fi/LAN as the till. Print its self-test page (usually: hold FEED while powering on) to read its **IP address**; set a **fixed/reserved IP** in the router, or the address will change.
2. In the app: role **Receipt**, route **Wi-Fi / LAN**, address `192.168.x.x:9100`, preset closest to the model (or Generic 80 mm / 58 mm), paper width to match the roll.
3. **Test** prints a short page. If Urdu or other non-Latin text is needed, choose **Image** mode.
4. Cash drawer: turn on "open drawer" only if the drawer is plugged into the printer's RJ11 port.

### 3.2 Label printer (TSPL / ZPL / CPCL), e.g. the POSPRO label printer
1. Load the label roll, close the lid, let the printer feed one label.
2. Add the printer: role **Label**, route **Wi-Fi / LAN** (or Bluetooth on Android), language **TSPL** for POSPRO/Xprinter/TSC, **ZPL** for Zebra, **CPCL** for portable printers. Keep **Image** mode.
3. Set the **label width × height** to the roll (40×30, 50×30, 38×25, 50×25) and the **resolution** (203 dpi is the usual; 300 dpi on some models).
4. **Print test label** (it shows the size, the edge and a barcode). If it prints white-on-black or the bars look inverted, turn on **Invert image** and test again.
5. **Darkness / speed**: the wizard shows a Darkness slider (starting at the preset's default) and, for TSPL/ZPL, a Speed 1–6; **Print test label** is right below. Later changes: Settings → Printers → sliders icon on the printer.
6. **Calibrate labels** makes the printer measure the gap (or the black mark, if the roll has one). Do this whenever the roll type changes.
7. Print labels from any entry point; the profile's label size wins over the template's size (the roll in the printer is what it is).

### 3.2.1 Label size, media position and the ruler (any new label printer)

**One size picker** is used everywhere (add-printer wizard, printer settings, template editor, Print labels sheet): presets (40×30, 50×30, 38×25, 50×25, 2″×1″ = 50.8×25.4, 4″×2″, 4″×6″), **Custom size…** (width, height, gap; mm or inch, 1″ = 25.4 mm, 0.1 mm precision) and saved custom sizes (named, per store; on the device when the server does not keep them). Width is limited to the printer's head (108 mm on the DT-150LP), height 10–300 mm, gap 0–10 mm. Template layouts use a **0.5 mm** inner margin (never 0: printers drift ±0.5–1 mm).

**Where does the sticker sit under the head? Measure it with the ruler — do this for every new label printer:**
1. Load the roll and **centre it with the media guides** (snug against the roll).
2. Wizard / printer settings → **Print ruler**. ONE label as wide as the whole head (SIZE = head width, no offset): a tick every 1 mm (longer at 5 and 10 mm), numbers 0, 5, 10 … 105 on top, 2½, 7½ … at the bottom.
3. Read the first and last number you can see on the sticker and where the sticker's left edge is on the ruler. That is the sticker's start position on the head.
4. Compare with the firmware's behaviour: a **centred** printer puts a label of width W at (head − W) / 2 from the head's left edge; a **left-aligned** printer at 0. If the sticker starts where that formula says, **no X offset is needed for any size**. If it is off by d mm, set the X offset to the difference (− = left), print ONE alignment label and adjust in 0.5 mm steps until the margins are equal.
5. A sticker that starts before 0 mm (outside the printable dots) cannot be fixed in software: move the roll / guides.

**DT-150LP (POSPRO, 108 mm / 4 in head) — verified on a real unit (2026-12-16):** the firmware **centres the SIZE width on the head** (measured: SIZE 40 mm starts at 34 mm, SIZE 50.8 mm at 28.6 mm). The preset is therefore *centred*, 2″×1″ (50.8×25.4 mm, gap 2 mm). **This unit's roll sits ~3.6 mm left of centre** even with the guides as tight as they go (ruler: sticker 25.0–75.5 mm instead of 28.6–79.4), so the preset's default X offset is **−3.5 mm** (0.5 mm steps) and the alignment label then had equal margins. **Other units may differ — run the ruler and set the offset from it.** **Centre the roll with the guides first, then use the ruler**; a perfectly centred roll would read ≈ 28.6–79.4 mm on the ruler (offset 0). The printer ignores a negative `REFERENCE`/`SHIFT`, so the X/Y offset is applied **inside the image**: on a centred printer SIZE is widened symmetrically by the shift (the sticker stays where it is, the content moves by the offset, nothing is cut), limited to ±(head − width) / 2.

### 3.3 Bluetooth printer on Android
1. Pair the printer in Android's Bluetooth settings first (PIN usually `0000` or `1234`).
2. In the app: route **Bluetooth (paired)**, choose the printer from the list, then the same steps as above. Grant the Bluetooth permission when asked.
3. Bluetooth is slower than Wi-Fi: large label batches go in jobs of at most 50 copies with progress and Cancel.
4. BLE-only printers are **not** supported on Android yet (see matrix).

### 3.4 iPhone / iPad
- **Wi-Fi/LAN printers**: as 3.1/3.2 (allow Local Network when asked).
- **BLE printers**: route **Bluetooth Low Energy**; keep the printer close; test first.
- **Anything else (Classic Bluetooth, USB)**: not possible from an iPhone. Use a Wi-Fi/LAN printer, or **AirPrint**: choose **System print** and print the receipt as a PDF, or the labels as an A4 sticker sheet.

### 3.5 Adding a printer model that is not in the list
- If it speaks **ESC/POS / TSPL / ZPL / CPCL**, no code is needed: pick the **Generic** preset (or the closest) and set language, size and resolution by hand.
- To add a **preset** (a named shortcut with the right defaults): add one entry to `PrinterPresets.all` in `lib/app/printing/models/printer_preset.dart` (id, name, role, language, width, height, mode — label presets use `PrintMode.raster` — plus `gapMm`, `cutter`, `untested: true` until it has been tried on real hardware) and a line in this file.
- To add a **new language**: implement a `PrintDriver` in `lib/app/printing/drivers/print_driver.dart` (native label, raster, probe, calibrate), register it in `PrintDrivers.of`, and add byte goldens in `test/golden_printing`.
- To add a **new transport** (BLE on Android, USB, a vendor SDK): implement `PrinterTransport`, give it a `RouteAvailability` entry. These need a new package or SDK, so they need approval first (name, licence, size, why).

### 3.6 Darkness and speed (label printers)
Each language counts darkness on its own scale, and the app stores and sends the value in that scale (changing the language in the wizard goes back to that language's default):

| Language | Setting | Range | Default | Command sent with every label |
|---|---|---|---|---|
| TSPL (POSPRO, Xprinter, TSC) | Darkness | 0–15 | 8 | `DENSITY n` |
| ZPL (Zebra) | Darkness | 0–30 | 15 | `~SDnn` (two digits) sent before the label |
| CPCL (portable) | Darkness | 0–200 in steps of 10 | 0 = the printer's own setting (nothing sent) | `TONE n` (only when above 0). **Unverified on hardware.** |
| TSPL, ZPL | Speed | 1–6 | 4 | `SPEED n` / `^PR` |
| CPCL | Speed | not sent | – | – |

"Preset default" in the sliders resets darkness and speed to the preset's values. Start from the default, print the test label, and change in small steps (about 1–2 on TSPL). Receipt (ESC/POS) printers have no darkness control here.

## 4. Troubleshooting

| Symptom | Likely cause → what to do |
|---|---|
| **"Could not connect" over Wi-Fi/LAN** | Wrong IP or port. Re-read the IP from the printer's self-test page; the usual port is 9100. A changed IP means the router gave it a new lease: reserve the IP. Check the till is on the **same network** (not the guest/mobile network). |
| **Works on the printer's own app / from a laptop but not from the phone** | **Wi-Fi client isolation / AP isolation** on the router or a guest network blocks device-to-device traffic. Turn it off for that network, or put both on the same non-guest SSID. On iOS also check Settings → Privacy → **Local Network** is on for the app. |
| **Connects, nothing prints** | Wrong language (TSPL printer set to ESC/POS, etc.): try another language in the profile, or use **Image** mode. Paper/label out, lid open, or the printer is in an error state (check its light). |
| **Bluetooth: printer not listed** | Not paired in Android settings yet; printer off or connected to another phone; on iOS Classic Bluetooth cannot work at all (use Wi-Fi/LAN or BLE). |
| **Label prints white-on-black, or the barcode will not scan because it is inverted** | Turn **Invert image** on for that printer and print the test label again. |
| **Label is shifted, or printing starts in the middle of the label, or a blank label comes out between labels** | **Gap calibration**: run **Calibrate labels**. Check the label **size and gap** in the profile match the roll; for rolls with a black mark use the black-mark option. |
| **Print is too light / too dark, or bars are smeared** | **Darkness** (and speed): Settings → Printers → the **sliders icon** on the label printer (also on the last step of Add printer). Change it, press **Print test label** right there, and save when it looks right. Too light: raise it; smeared bars or a label that curls: lower it and/or slow the speed. Wrong label stock (thermal-transfer vs direct thermal) also looks like this. See 3.6. |
| **Text on the label differs from the preview** | The printer is in **native text** mode; its own font is wider than the raster font. Switch the printer to **Image** mode (recommended), or accept the native look; the preview in native mode already shows the cut. |
| **Barcode does not scan at the till** | Do **not** print items without a barcode: the app now stops and offers "Generate barcodes now". Make sure the barcode is at least 6 mm tall and printed at the right darkness; try Image mode at 203 dpi; scan a printed test label before printing a batch. |
| **A4 sheet: stickers are not aligned with the printed boxes** | Print the sheet at **100 % / "Actual size"** (not "Fit to page"). Then **Calibrate sheet alignment** (X/Y ±5 mm, 0.5 mm steps) and use **Print alignment test** against a real sheet; the shift is saved per layout on this device. The layouts are Avery-style approximations: a different brand may need the calibration or may not match. |
| **A batch stops halfway** | The message says how many labels were already printed. Fix the cause (paper, connection) and print the rest; do not reprint the whole batch. Cancel stops before the next job (jobs are at most 50 labels). |

## 5. Real-device checklist (nothing here has been run yet)

Tick each line on the real device and write the result next to it. Stop and report at the first failure; do not skip ahead.

### 5.1 POSPRO label printer (TSPL) — do these in this order
1. **TSPL polarity / "Invert image" check — FIRST.** Add the printer (role Label, preset *POSPRO label (TSPL)*, Wi-Fi/LAN, **Image** mode). **Print test label.** Is the text **black on white**? If it is white on black, or the barcode looks inverted: switch **Invert image** on, print the test label again, and write down which setting is right for this model. *Do not continue until the test label is black on white.*
2. **Gap calibration.** Press **Calibrate labels**; the printer should feed one or a few labels and stop at the gap. Print the test label again: the edge line must sit on the label edge, with no blank label between prints. Note the label size and gap used.
3. **Raster label 40 × 30 mm.** In the profile set 40 × 30 mm (203 dpi). Open **Print labels** with 3 items and print **3 labels**: nothing cut off at any edge, the name, price and barcode all visible, same look as the preview.
4. **Scan the printed label at the till.** Take the printed label to the till, scan the barcode with the real scanner (and the phone camera): the right product is added to the sale, every time, for all 3 items. Also try one label with a **generated** barcode ("Generate barcodes now" on an item that had none).
5. **Darkness and speed.** Settings → Printers → sliders icon on the POSPRO. Print the test label at the default (8), then at 5 and at 11: the difference must be visible, the barcode must stay crisp, and **Save** must keep the chosen value after leaving and re-opening the screen. Write down the value that gives the best scanning label.
6. Then: 50 × 30 mm and 38 × 25 mm labels; a batch of ~120 labels (progress counts up, **Cancel** stops cleanly); the **native text** mode (compare with its preview, long name cut where the preview cuts it); 300 dpi if the model has it.
7. Unplug / power off mid-batch: the app must say how many labels printed and offer the A4 sheet.

### 5.2 Wi-Fi / LAN receipt printer (ESC/POS)
1. Add by IP (fixed IP), **Test** prints. Print a real sale receipt: width right (58 / 80 mm), no cut-off text, totals aligned.
2. A receipt with Urdu text in **Image** mode prints correctly; the logo prints.
3. Cutter cuts after the receipt; the cash drawer opens only if enabled and wired.
4. Printer off during a sale: a plain-language error, the sale itself is not lost, and **Reprint** works afterwards.
5. Router restart: reconnect works without re-adding the printer (with a reserved IP).

### 5.3 Bluetooth printer on Android
1. Pair in Android settings, add in the app, **Test**. Print a receipt and a 20-label batch.
2. Move out of range mid-print: clear error, retry works after coming back.
3. Deny the Bluetooth permission once: the app explains and offers a way forward.
4. Confirm a **BLE-only** printer is clearly reported as not supported (the reason is shown), not silently failing.

### 5.4 iPhone: AirPrint / system print
1. Receipt as PDF through **System print** to an AirPrint printer (or Save as PDF): layout correct.
2. **A4 sticker sheet**, 40 per sheet, **start at label 26**: print on plain A4 at 100 %, hold over a real sticker sheet against the light. Use **Print alignment test**, adjust X/Y until the outlines sit on the stickers, then print the real sheet. Repeat for 65 and 24 per sheet if those are used. Record the X/Y that was needed.
3. **Share as PDF** opens the share sheet.
4. On a Wi-Fi/LAN printer (Local Network permission appears the first time) and, if available, a BLE printer: Test prints.
5. Confirm Classic Bluetooth and USB are hidden with their reason on the iPhone.

### 5.5 After the checklist
Remove the "untested" flag from any preset that passed, record the settings that worked (language, size, dpi, invert, gap, darkness) next to the model name in the table below, and report anything that differed from this document.

| Model | Transport | Language | Size / dpi | Invert | Gap / darkness | Result / date |
|---|---|---|---|---|---|---|
| POSPRO label | | TSPL | | | gap / darkness: | |
| Wi-Fi receipt | | | | – | – | |
| Android Bluetooth | | | | – | – | |
| iPhone AirPrint | | | A4 | – | X/Y: | |
