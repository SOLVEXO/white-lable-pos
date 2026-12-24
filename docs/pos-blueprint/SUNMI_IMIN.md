# Sunmi and iMin built-in hardware

Status: implemented and unit-tested with fake vendor gateways. **Not yet run on a real Sunmi or iMin device** (we have none) — use the checklist below.

## Packages (approved)
| Package | Version | Licence (pub.dev licence page) | Used for |
|---|---|---|---|
| `sunmi_printer_plus` | 4.1.1 (`^4.1.1`) | BSD-3-Clause — "Copyright (c) 2021 Tan Zi Gang. All rights reserved." | Sunmi printer (raw ESC/POS), cash drawer, status |
| `imin_printer` | 0.7.5 | BSD 3-Clause License — "Copyright (c) 2023, iminsoftware" | iMin printer (raw ESC/POS), cash box, status |

`imin_vice_screen` (BSD 3-Clause, "Copyright (c) 2024, iminsoftware") and `imin_hardware_plugin` (BSD 3-Clause, "Copyright (c) 2026, iMin Technology Pte. Ltd.") qualify on licence but were **not added**: `imin_vice_screen` adds the `SYSTEM_ALERT_WINDOW` permission to the whole app (a Play review risk for every phone user), and our own Kotlin Presentation display (`SecondDisplay.kt`, L4) already drives a second screen on any Android device, including iMin's. `sunmi_printer_plus` 4.2.1 exists; the resolver picked 4.1.1 for our Flutter 3.35.6 / Dart 3.9. Both plugins build with our minSdk (`flutter.minSdkVersion`; plugins need 21). A transitive `logger` came in with `imin_printer`.

## How it fits
* `VendorSdk` (existing interface, `lib/app/data/terminal/vendor_sdk.dart`) gained `printerProblem()` (null = ready, else "out of paper", "cover open" …).
* Adapters: `sunmi_adapter.dart`, `imin_adapter.dart`. All vendor calls go through a small gateway interface (`SunmiGateway`, `IminGateway`); the plugin-backed gateway is the only code that touches the packages, so tests use fakes.
* `BuiltInTerminal.detect()` (called once in `main.dart`) reads `Build.manufacturer/brand/model` (existing `solvexo/device_identity` channel) and asks `VendorSdkRegistry.standard()` for the adapter. An ordinary phone or tablet gets none and nothing changes.
* `VendorSdkTransport` makes the built-in printer a normal `PrinterTransport` (route `vendorSdk`), so receipts, tax documents, labels, Urdu / logo raster images, QR and barcodes — everything is already ESC/POS bytes — go through the same dispatcher. A lone drawer pulse (`ESC p`) is sent to the vendor's cash-drawer call.
* The add-printer wizard shows **"Built-in printer (Sunmi)" / "(iMin)"** as a connection type only on those devices; it skips the search step and goes straight to the printer type (58 / 80 mm ESC/POS presets).
* Failure handling: out of paper / cover open is reported before sending, in plain words (and in Urdu). Any SDK failure ends in the usual `PrintResult.failed` with the **system print** and **share** fallbacks. Printing is never part of a sale.
* Customer display: unchanged — our own second-screen Presentation. The adapters report no `customerDisplay` feature.

## Support matrix
| Capability | Sunmi | iMin | Phone / tablet |
|---|---|---|---|
| Built-in printer, raw ESC/POS (text, raster Urdu / logo, QR, barcode) | yes (`printRawData`) | yes (`sendRAWData`) | n/a — normal chain |
| Paper cut | printer's own ESC/POS cut bytes (where the model has a cutter) | same | n/a |
| Paper / cover status | `SunmiConfig.getStatus` (text, matched loosely) | `getPrinterStatus` (code 0 = ok) | n/a |
| Cash drawer | `SunmiDrawer.openDrawer` | `openCashBox` | via printer's drawer port as before |
| Customer display | own Presentation display | own Presentation display | same |
| Scanner | not through the SDK (HID / camera as before) | same | same |
| iOS | no | no | unchanged |

## Real-device checklist (Sunmi V2 / V2s / T2 and iMin D1 / D4 / Swift)
1. Install the debug build; Settings → Printers shows "Terminal detected: SUNMI/IMIN. Add its built-in printer…".
2. Add printer → Receipts → **Built-in printer (…)** → pick the 58 mm (or 80 mm) ESC/POS preset → test step: **Print test page** prints. Save.
3. Make a cash sale with auto-print on: receipt prints, the drawer (if any) opens.
4. Urdu: switch language to Urdu, print a receipt: Urdu text and the store logo render (raster image mode); QR and barcode appear.
5. Open the paper door / remove paper, print: the app says "out of paper" / "cover open" and offers System print / Share; refill, print works without restarting the app.
6. Settings → Printers → **Open drawer** (and a cash sale with "kick drawer" on).
7. Kill the vendor print service (force stop "Sunmi Printer Service" / iMin service), print: plain failure with fallbacks; next print recovers.
8. Label sheet print (58 mm) still works through the same route.
9. A normal phone with the same build: no Built-in option, wizard unchanged.
10. Note which models cut paper and the exact status text each model returns — update `interpretSunmiStatus` / `interpretIminStatus` if a model words it differently.

Unknowns until a device is tested: Sunmi `Status.toString()` wording per model, whether `printRawData` needs `startTransactionPrint` for long raster jobs, cutter bytes on models without a cutter, 80 mm vs 58 mm auto-detection (the user picks the width in the wizard for now).
