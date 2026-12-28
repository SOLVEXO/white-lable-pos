import 'dart:async';
import 'dart:io';

import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:flutter/painting.dart' show TextAlign;
import 'package:get/get.dart';
import 'package:solvexo_pos/app/printing/transport/printer_transport.dart';
import 'package:solvexo_pos/app/data/services/network_printer_transport.dart';
import 'package:solvexo_pos/app/printing/drivers/print_driver.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/printer_profile_store.dart';
import 'package:solvexo_pos/app/l10n/app_locale.dart';
import 'package:solvexo_pos/app/l10n/app_translations.dart';
import 'package:solvexo_pos/app/printing/raster/doc_raster.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';
import 'package:solvexo_pos/utils/tax_document_escpos.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';
import 'package:solvexo_pos/utils/receipt_escpos_builder.dart';

export 'package:solvexo_pos/app/printing/transport/printer_transport.dart';

/// Receipt printing. What is supported where:
///  * **Android** — Bluetooth *Classic* (SPP) ESC/POS printers paired in the system Bluetooth settings, and **network
///    (Wi-Fi/Ethernet) ESC/POS printers on TCP port 9100**.
///  * **iOS** — Bluetooth **Low Energy** printers only (CoreBluetooth; no Classic/SPP without Apple's MFi programme, no "paired"
///    list — the picker shows nearby BLE devices), **network printers on port 9100** (needs the Local Network permission), and the
///    PDF/Share/AirPrint route, which works everywhere. The typical cheap 58 mm Classic printer will NOT work on iOS.
///  * Network printing is identical on both platforms (raw sockets), so a Wi-Fi/Ethernet printer is the one choice that works on
///    every device.
///
/// Printing is best effort and NEVER part of the sale: a failure is reported, the sale is already saved, and the receipt can be
/// reprinted or shared (PDF/text) from the sale's detail screen.
///
/// Settings (paper width, auto-print, copies, cash-drawer kick) are per DEVICE and kept in preferences.
class ThermalPrinterService extends GetxController {
  ThermalPrinterService({
    PrinterTransport? transport,
    PrinterTransport? networkTransport,
    Duration reconnectDelay = const Duration(milliseconds: 700),
    PrintDispatcher? dispatcher,
    PrinterProfileStore? store,
    PrintPlatform? platform,
    Duration keepAlive = Duration.zero,
  })  : platform = platform ?? currentPrintPlatform(),
        dispatcher = dispatcher ?? PrintDispatcher(bluetooth: transport, network: networkTransport, reconnectDelay: reconnectDelay, platform: platform, keepAlive: keepAlive),
        _store = store ?? PrinterProfileStore(),
        _bluetooth = transport ?? BluetoothPrinterTransport();

  static const kindBluetooth = 'bluetooth';
  static const kindNetwork = 'network';

  final PrintPlatform platform;

  /// The route layer (Network / Bluetooth / BLE / USB / system print / vendor SDK) used for every printer of this device.
  final PrintDispatcher dispatcher;
  final PrinterProfileStore _store;
  final PrinterTransport _bluetooth;

  /// Every printer set up on this device (several roles). The RECEIPT printer's fields are mirrored into the legacy Rx values below, so
  /// existing screens and controllers keep working unchanged.
  final RxList<PrinterProfile> profiles = <PrinterProfile>[].obs;

  final RxString savedPrinterName = ''.obs;
  final RxString savedPrinterAddress = ''.obs;

  /// Which transport the remembered receipt printer uses (`bluetooth` or `network`).
  final RxString savedPrinterKind = kindBluetooth.obs;
  bool get isNetworkPrinter => savedPrinterKind.value == kindNetwork;

  /// 58 or 80 (mm).
  final RxInt paperMm = 80.obs;
  final RxBool autoPrint = false.obs;
  final RxInt copies = 1.obs;
  final RxBool kickDrawer = false.obs;

  static const _kPaper = 'pos_printer_paper_mm';
  static const _kAuto = 'pos_printer_auto_print';
  static const _kCopies = 'pos_printer_copies';
  static const _kDrawer = 'pos_printer_drawer_kick';
  static const _kKind = 'pos_printer_kind';

  /// Where the last failure message of a background print goes (the UI shows it as a non-blocking notice).
  void Function(String message)? onBackgroundFailure;

  Future<void> init() async {
    savedPrinterName.value = await AppPreferences.getPosPrinterName() ?? '';
    savedPrinterAddress.value = await AppPreferences.getPosPrinterAddress() ?? '';
    savedPrinterKind.value = (await AppPreferences.getString(_kKind)) == kindNetwork ? kindNetwork : kindBluetooth;
    paperMm.value = int.tryParse(await AppPreferences.getString(_kPaper) ?? '') == 58 ? 58 : 80;
    autoPrint.value = (await AppPreferences.getString(_kAuto)) == '1';
    copies.value = (int.tryParse(await AppPreferences.getString(_kCopies) ?? '') ?? 1).clamp(1, 5);
    kickDrawer.value = (await AppPreferences.getString(_kDrawer)) == '1';
    profiles.assignAll(await _store.loadMigrating());
    _fixLegacyRoutes();
    _syncFromReceiptProfile();
  }

  // ── profiles ───────────────────────────────────────────────────────────────────────────────────────────────────────────

  /// A migrated "bluetooth" printer on an iPhone is a BLE printer (the only Bluetooth iOS can use).
  void _fixLegacyRoutes() {
    for (var i = 0; i < profiles.length; i++) {
      final p = profiles[i];
      if (platform == PrintPlatform.ios && p.route == PrinterRoute.bluetoothClassic) profiles[i] = p.copyWith(route: PrinterRoute.ble);
    }
  }

  /// Opens the Bluetooth link of the label printer (else the receipt printer) in the background — app start, after unlock — so the first label
  /// prints in seconds instead of waiting for the connect. Silent: no prompt, no error.
  Future<void> warmUpPrinter() async {
    final p = profileFor(PrinterRole.label) ?? receiptProfile;
    if (p == null) return;
    await dispatcher.warmUp(p);
  }

  PrinterProfile? get receiptProfile {
    for (final p in profiles) {
      if (p.id == PrinterProfileStore.legacyReceiptId) return p;
    }
    for (final p in profiles) {
      if (p.role == PrinterRole.receipt) return p;
    }
    return null;
  }

  /// The printer for [role]. Kitchen tickets use the receipt printer unless a kitchen printer is set up.
  PrinterProfile? profileFor(PrinterRole role) {
    for (final p in profiles) {
      if (p.role == role) return p;
    }
    return role == PrinterRole.kitchen ? receiptProfile : null;
  }

  List<PrinterProfile> profilesOf(PrinterRole role) => [for (final p in profiles) if (p.role == role) p];

  void _syncFromReceiptProfile() {
    final r = receiptProfile;
    if (r == null) return;
    savedPrinterName.value = r.name;
    savedPrinterAddress.value = r.address;
    savedPrinterKind.value = r.route == PrinterRoute.network ? kindNetwork : kindBluetooth;
    paperMm.value = r.widthMm == 58 ? 58 : 80;
    copies.value = r.copies.clamp(1, 5);
    kickDrawer.value = r.drawerKick;
  }

  Future<void> _mirrorLegacy(PrinterProfile? r) async {
    if (r == null) {
      await AppPreferences.clearPosPrinter();
      await AppPreferences.removeKey(_kKind);
      return;
    }
    await AppPreferences.setPosPrinter(address: r.address, name: r.name);
    await AppPreferences.setString(_kKind, r.route == PrinterRoute.network ? kindNetwork : kindBluetooth);
    await AppPreferences.setString(_kPaper, '${r.widthMm == 58 ? 58 : 80}');
    await AppPreferences.setString(_kCopies, '${r.copies}');
    await AppPreferences.setString(_kDrawer, r.drawerKick ? '1' : '0');
  }

  /// Adds or replaces a profile (matched by id) and saves. The receipt printer also refreshes the legacy values.
  Future<void> saveProfile(PrinterProfile p) async {
    final i = profiles.indexWhere((e) => e.id == p.id);
    if (i >= 0) {
      profiles[i] = p;
    } else {
      profiles.add(p);
    }
    await _store.save(profiles.toList());
    if (identical(receiptProfile, p) || receiptProfile?.id == p.id) {
      _syncFromReceiptProfile();
      await _mirrorLegacy(p);
    }
  }

  Future<void> removeProfile(String id) async {
    final wasReceipt = receiptProfile?.id == id;
    profiles.removeWhere((e) => e.id == id);
    await _store.save(profiles.toList());
    if (wasReceipt) {
      final next = receiptProfile;
      await _mirrorLegacy(next);
      if (next == null) {
        savedPrinterName.value = '';
        savedPrinterAddress.value = '';
        savedPrinterKind.value = kindBluetooth;
      } else {
        _syncFromReceiptProfile();
      }
    }
  }

  String newProfileId() => 'p${DateTime.now().microsecondsSinceEpoch}';

  // ── legacy single-printer API (the receipt printer) ─────────────────────────────────────────────────────────────────────

  bool get hasSavedPrinter => savedPrinterAddress.value.isNotEmpty;
  PaperSize get paperSize => paperMm.value == 58 ? PaperSize.mm58 : PaperSize.mm80;

  Future<void> _patchReceipt(PrinterProfile Function(PrinterProfile) f) async {
    final r = receiptProfile;
    if (r != null) await saveProfile(f(r));
  }

  Future<void> setPaperMm(int mm) async {
    paperMm.value = mm == 58 ? 58 : 80;
    await AppPreferences.setString(_kPaper, '${paperMm.value}');
    await _patchReceipt((r) => r.copyWith(widthMm: paperMm.value.toDouble()));
  }

  Future<void> setAutoPrint(bool v) async {
    autoPrint.value = v;
    await AppPreferences.setString(_kAuto, v ? '1' : '0');
  }

  Future<void> setCopies(int n) async {
    copies.value = n.clamp(1, 5);
    await AppPreferences.setString(_kCopies, '${copies.value}');
    await _patchReceipt((r) => r.copyWith(copies: copies.value));
  }

  Future<void> setKickDrawer(bool v) async {
    kickDrawer.value = v;
    await AppPreferences.setString(_kDrawer, v ? '1' : '0');
    await _patchReceipt((r) => r.copyWith(drawerKick: v));
  }

  Future<bool> get isBluetoothEnabled => _bluetooth.bluetoothEnabled;

  Future<List<PosPrinterOption>> listPairedPrinters() async {
    if (!await _bluetooth.permissionGranted) return [];
    return _bluetooth.discover();
  }

  PrinterRoute _routeForKind(String kind) => kind == kindNetwork ? PrinterRoute.network : (platform == PrintPlatform.ios ? PrinterRoute.ble : PrinterRoute.bluetoothClassic);

  /// Makes [printer] THE receipt printer (the one the old single-printer picker chooses).
  Future<void> selectPrinter(PosPrinterOption printer) async {
    final existing = receiptProfile;
    final p = (existing ?? PrinterProfile(id: PrinterProfileStore.legacyReceiptId, name: printer.name, cutter: true)).copyWith(
      name: printer.name,
      route: _routeForKind(printer.kind),
      address: printer.address,
      widthMm: paperMm.value.toDouble(),
      copies: copies.value,
      drawerKick: kickDrawer.value,
    );
    await saveProfile(p);
    // saveProfile mirrors only when the profile is already the receipt one; for a first printer do it explicitly
    await _mirrorLegacy(p);
    _syncFromReceiptProfile();
  }

  /// Remembers a network printer by IP. Returns an error text for an invalid address, or null when saved.
  Future<String?> selectNetworkPrinter({required String name, required String host, String? port}) async {
    final parsed = NetworkPrinterAddress.parse(host, port);
    if (parsed.error != null) return parsed.error;
    final a = parsed.address!;
    await selectPrinter(PosPrinterOption(name: name.trim().isEmpty ? 'Network printer ${a.host}' : name.trim(), address: a.id, kind: kindNetwork));
    return null;
  }

  Future<void> forgetPrinter() async {
    final r = receiptProfile;
    if (r != null) {
      profiles.removeWhere((e) => e.id == r.id);
      await _store.save(profiles.toList());
    }
    await AppPreferences.clearPosPrinter();
    await AppPreferences.removeKey(_kKind);
    savedPrinterName.value = '';
    savedPrinterAddress.value = '';
    savedPrinterKind.value = kindBluetooth;
  }

  // ── printing ───────────────────────────────────────────────────────────────────────────────────────────────────────────

  /// Runs [bytes] over the receipt printer. Returns a plain-language error, or null on success.
  Future<String?> _withPrinter(Future<List<int>> Function() bytes, {PrinterProfile? profile}) async {
    final p = profile ?? receiptProfile;
    if (p == null || p.address.isEmpty) return 'No printer selected. Pick one in Settings → Receipt printer first.';
    return (await dispatcher.sendWith(p, bytes)).error;
  }

  Future<List<int>> _rasterBytes(List<RasterLine> lines, PrinterProfile p) async {
    final bmp = await PrintRasterizer.lines(lines, widthDots: _dotsFor(p));
    return PrintDrivers.of(p.language).raster(bmp, p, copies: 1);
  }

  /// Printable dots across a receipt: 58 mm → 384, 80 mm → 576 (203 dpi), derived from the profile's dpi otherwise.
  int _dotsFor(PrinterProfile p) => p.widthMm <= 58 ? 384 : 576;

  /// Prints [receipt] [copies] times (and kicks the drawer first when [openDrawer]). Returns an error message or null.
  Future<String?> printReceipt({required ReceiptData receipt, bool openDrawer = false, PaperSize? paperSize}) {
    final p = receiptProfile;
    if (p != null && p.mode == PrintMode.raster) {
      return _withPrinter(() async {
        final one = await _rasterBytes(DocRaster.receipt(receipt, paperMm: p.widthMm <= 58 ? 58 : 80, labels: AppLocalePreference.current == AppLanguage.ur ? ReceiptLabels.urdu : ReceiptLabels.english), p.copyWith(language: p.language));
        return [
          if (openDrawer) ...const [0x1B, 0x70, 0x00, 0x19, 0xFA],
          for (var i = 0; i < copies.value.clamp(1, 5); i++) ...one,
        ];
      });
    }
    return _withPrinter(() => ReceiptEscPosBuilder.build(data: receipt, paperSize: paperSize ?? this.paperSize, copies: copies.value, openDrawer: openDrawer));
  }

  /// Prints a tax document (invoice / credit note / return receipt) laid out by [TaxDocumentEscPos]. [build] gets the characters per line
  /// for the CURRENT paper width. Returns an error message or null, exactly like [printReceipt].
  Future<String?> printDocument(List<DocLine> Function(int cols) build) {
    final p = receiptProfile;
    final lines = build(ReceiptEscPosBuilder.columnsFor(paperMm.value));
    if (p != null && p.mode == PrintMode.raster) {
      return _withPrinter(() => _rasterBytes(DocRaster.fromDocLines(lines, widthDots: _dotsFor(p)), p));
    }
    return _withPrinter(() => TaxDocumentEscPos.bytes(lines, paperSize: paperSize));
  }

  Future<String?> printTest() {
    final p = receiptProfile;
    if (p != null && p.mode == PrintMode.raster) {
      return _withPrinter(() => _rasterBytes(const [
            RasterLine('Solvexo POS', size: 40, bold: true, align: TextAlign.center),
            RasterLine('Test print (image mode)', align: TextAlign.center),
            RasterLine('اردو ٹیسٹ — Urdu test', align: TextAlign.center),
            RasterLine('If this line is readable, printing is set up.', align: TextAlign.center),
          ], p));
    }
    return _withPrinter(() => ReceiptEscPosBuilder.buildTest(paperSize: paperSize, openDrawer: kickDrawer.value));
  }

  /// Just the drawer pulse (cash sale with no receipt to print).
  Future<String?> openDrawer() async {
    return _withPrinter(() async {
      final g = Generator(paperSize, await CapabilityProfile.load());
      return g.drawer();
    });
  }

  /// Called after a sale is saved. Never throws, never blocks the caller: prints (when auto-print is on) and kicks the drawer
  /// on cash sales (when enabled), reporting any failure through [onBackgroundFailure] only.
  void afterSale({ReceiptData? receipt, required bool hadCash}) {
    final wantsDrawer = kickDrawer.value && hadCash;
    final r = receipt;
    final wantsPrint = autoPrint.value && r != null;
    if (!hasSavedPrinter || (!wantsDrawer && !wantsPrint)) return;
    unawaited(() async {
      final err = wantsPrint ? await printReceipt(receipt: r, openDrawer: wantsDrawer) : await openDrawer();
      if (err != null) onBackgroundFailure?.call('Receipt did not print: $err');
    }());
  }

  /// Human description of what this platform's printer support is (shown in the picker).
  static String get platformNote => Platform.isIOS
      ? 'iPhone/iPad can print to Bluetooth Low Energy (BLE) printers or to Wi-Fi/Ethernet (network) printers. Bluetooth Classic printers are not supported by iOS — use a BLE or network printer, or share the receipt as PDF.'
      : "Bluetooth: pair the printer in the device's Bluetooth settings first, then pick it here. Network: add a Wi-Fi/Ethernet printer by its IP address (port 9100).";
}
