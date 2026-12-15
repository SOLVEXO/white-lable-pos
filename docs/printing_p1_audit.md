# Printing — P1.1 audit (what exists today)

## Code map
| Piece | File | Role | Risk if moved |
|---|---|---|---|
| `ThermalPrinterService` (GetX, permanent) | `lib/app/data/services/thermal_printer_service.dart` | Facade: ONE saved printer (name/address/kind), paper 58/80, auto-print, copies, drawer kick; `_withPrinter` = check BT → connect (1 retry) → write → always disconnect; `afterSale` never throws | Used by 8 controllers/views (sale success, sale detail, documents, daybook, settings, about/help test, home, return). Public API must stay. |
| `PrinterTransport` + `PosPrinterOption` | same file | byte-transport interface (`connect/write/disconnect/discover`, `bluetoothEnabled`, `permissionGranted`) | Tests (`printing_test`, `network_printing_test`) implement it with fakes → keep signature. |
| `BluetoothPrinterTransport` | same file | `print_bluetooth_thermal` 1.2.1 | see BLE note below |
| `NetworkPrinterTransport`, `NetworkPrinterAddress`, `NetworkPrinterDiscovery` | `network_printer_transport.dart` | raw TCP :9100, /24 scan | solid, reused as is |
| `ReceiptEscPosBuilder` | `lib/utils/receipt_escpos_builder.dart` | `ReceiptData` → ESC/POS (esc_pos_utils_plus `Generator`), Latin-1 only (`printable()` → `?`), logo via `LogoBitmap.escPos()` | golden-pinned indirectly; NOT touched |
| `TaxDocumentEscPos` / `DocLine` | `tax_document_escpos.dart` | tax docs → `DocLine`s → text snapshot (`test/golden_thermal/*.txt`) or ESC/POS | NOT touched |
| `DaybookEscPos` | `daybook_escpos.dart` | daybook → `DocLine`s | NOT touched |
| `LogoBitmap` / `ReceiptLogo.dither` | `receipt_logo.dart` | RGBA → Floyd–Steinberg 1-bit, `GS v 0` | reused by the new raster layer |
| PDF / system print | `pos_pdf_viewer/pdf_viewer_view.dart`, `*_pdf.dart`, `printing` ^5.14.3 | PDF view / print / share | reused as SystemPrint fallback |
| Settings UI | `pos_printer_picker_sheet.dart`, `pos_printer_settings_sheet.dart`, `PosSettingsController` tiles | one-printer picker | replaced by Printers list + wizard; old sheets kept until the wizard is accepted |
| Prefs | `AppPreferences` `pos_printer_address/name`, `pos_printer_kind/paper_mm/auto_print/copies/drawer_kick` | single printer | migrated into a receipt profile; legacy keys mirrored (safe downgrade) |

## Findings
1. **Receipt printing is ESC/POS only, Latin-1 only.** Urdu/Arabic/CJK become `?`. Raster mode is the only way to print them.
2. **`print_bluetooth_thermal` covers BLE on iOS only** (CoreBluetooth scan + GATT write; "paired list" = nearby devices). On Android it is Bluetooth *Classic* SPP only. **BLE on Android needs a new package (e.g. `flutter_blue_plus`) → not added; stub says "needs approval".** The iOS BLE write path is chunked inside the plugin; large raster jobs over BLE are untested.
3. No USB, no vendor SDK, no label languages, no multi-printer, no role concept, no fallback beyond "share PDF" from the sale detail.
4. `Info.plist` already has Bluetooth + Local Network usage strings; `AndroidManifest` has BLUETOOTH_SCAN/CONNECT (+legacy). No new permissions needed for P1.
5. Pre-existing: `LogoBitmap` is receipt-shaped (width multiple of 8, MSB first, 1 = black) — exactly what every raster command needs, so it is reused as THE raster type.

## What P1 does NOT change
Receipt/tax-doc/daybook byte output (golden thermal tests + printing tests stay as they are). New layers are added beside them; `ThermalPrinterService` becomes a thin facade over the receipt profile.
