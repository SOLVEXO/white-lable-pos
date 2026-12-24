import 'package:solvexo_pos/app/data/terminal/built_in_terminal.dart';
import 'package:solvexo_pos/app/data/terminal/vendor_sdk.dart';
import 'package:solvexo_pos/app/printing/transport/printer_transport.dart';

/// The built-in printer of a Sunmi / iMin terminal as an ordinary [PrinterTransport]: the same ESC/POS bytes every other route gets (receipts,
/// raster Urdu / logo images, QR and barcodes are all inside them), handed to the vendor service. Nothing here knows about a sale; if the SDK
/// is missing or fails, [PrintDispatcher] reports it and offers the normal fallbacks (system print, share).
class VendorSdkTransport implements PrinterTransport {
  VendorSdkTransport({VendorSdk? Function()? sdk}) : _sdk = sdk ?? (() => BuiltInTerminal.sdk);
  final VendorSdk? Function() _sdk;

  /// ESC p m t1 t2 — the drawer pulse every ESC/POS builder here writes. On a terminal it goes to the vendor's cash-drawer call instead.
  static bool isDrawerPulse(List<int> b) => b.length == 5 && b[0] == 0x1B && b[1] == 0x70;

  @override
  Future<bool> get bluetoothEnabled async => true;
  @override
  Future<bool> get permissionGranted async => true;

  /// Why the last [connect] said no ("The built-in printer is out of paper." …) — the dispatcher shows it instead of a generic message.
  String? lastProblem;

  @override
  Future<bool> connect(String address) async {
    lastProblem = null;
    final s = _sdk();
    if (s == null || !s.features.contains(TerminalFeature.builtInPrinter)) {
      lastProblem = 'The built-in printer is not available.';
      return false;
    }
    lastProblem = await s.printerProblem(); // out of paper / cover open: say so before sending, not after
    return lastProblem == null;
  }

  @override
  Future<bool> write(List<int> bytes) async {
    final s = _sdk();
    if (s == null) return false;
    if (isDrawerPulse(bytes)) return s.openCashDrawer();
    return s.printRaw(bytes);
  }

  @override
  Future<void> disconnect() async {}

  @override
  Future<List<PosPrinterOption>> discover() async {
    final s = _sdk();
    if (s == null || !s.features.contains(TerminalFeature.builtInPrinter)) return const [];
    return [PosPrinterOption(name: 'Built-in printer (${BuiltInTerminal.vendorName})', address: 'builtin', kind: 'vendor')];
  }
}
