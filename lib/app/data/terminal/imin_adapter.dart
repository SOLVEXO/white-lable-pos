/// iMin built-in printer / cash box behind [VendorSdk], on the approved `imin_printer` package (BSD-3-Clause, published by iMin). The vendor
/// calls sit behind [IminGateway] so the adapter is tested with a fake. The customer screen is NOT done through `imin_vice_screen`: that package
/// adds the SYSTEM_ALERT_WINDOW permission to the app, and our own Kotlin Presentation display (SecondDisplay.kt) already drives iMin's second screen.
library;

import 'dart:typed_data';

import 'package:imin_printer/imin_printer.dart';
import 'package:solvexo_pos/app/data/terminal/vendor_sdk.dart';

abstract class IminGateway {
  Future<bool> init();
  Future<void> escPos(List<int> bytes);
  Future<void> openCashBox();

  /// `{code, msg}` of the printer status (code "0" = normal), or null.
  Future<Map<String, dynamic>?> status();
}

class PluginIminGateway implements IminGateway {
  final IminPrinter _printer = IminPrinter();

  @override
  Future<bool> init() async => (await _printer.initPrinter()) ?? false;
  @override
  Future<void> escPos(List<int> bytes) => _printer.sendRAWData(Uint8List.fromList(bytes));
  @override
  Future<void> openCashBox() => _printer.openCashBox();
  @override
  Future<Map<String, dynamic>?> status() => _printer.getPrinterStatus();
}

class IminVendorSdk implements VendorSdk {
  IminVendorSdk({IminGateway? gateway, Set<TerminalFeature>? features}) : _g = gateway ?? PluginIminGateway(), features = features ?? TerminalDetector.expectedFeatures(TerminalVendor.imin).difference({TerminalFeature.scanner, TerminalFeature.customerDisplay});
  final IminGateway _g;
  bool? _ready;

  @override
  TerminalVendor get vendor => TerminalVendor.imin;
  @override
  final Set<TerminalFeature> features;

  Future<bool> _init() async {
    if (_ready == true) return true;
    try {
      _ready = await _g.init();
    } catch (_) {
      _ready = false;
    }
    return _ready!;
  }

  @override
  Future<bool> printRaw(List<int> bytes) async {
    if (!features.contains(TerminalFeature.builtInPrinter)) return false;
    try {
      if (!await _init()) return false;
      await _g.escPos(bytes);
      return true;
    } catch (_) {
      _ready = null;
      return false;
    }
  }

  @override
  Future<bool> openCashDrawer() async {
    if (!features.contains(TerminalFeature.cashDrawer)) return false;
    try {
      if (!await _init()) return false;
      await _g.openCashBox();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> printerProblem() async {
    try {
      if (!await _init()) return 'The built-in printer is not available.';
      return interpretIminStatus(await _g.status());
    } catch (_) {
      return null;
    }
  }

  /// iMin status code "0" is normal; the message names the fault otherwise ("Printer out of paper", "Printer cover is not closed" …).
  static String? interpretIminStatus(Map<String, dynamic>? st) {
    if (st == null) return null;
    final code = '${st['code'] ?? ''}';
    if (code == '0' || code.isEmpty || code == 'null') return null;
    final msg = '${st['msg'] ?? ''}'.toLowerCase();
    if (msg.contains('paper')) return 'The built-in printer is out of paper.';
    if (msg.contains('cover')) return 'The printer cover is open.';
    if (msg.contains('hot') || msg.contains('overheat')) return 'The printer is too hot — wait a moment.';
    if (code == '-1') return null; // "unknown" is not a fault
    return 'The built-in printer reports a problem.';
  }

  /// Not through the vendor SDK (see the library note): the till's own second-screen display handles iMin's customer screen.
  @override
  Future<bool> showOnCustomerDisplay(String line1, [String? line2]) async => false;

  @override
  Stream<String> get scans => const Stream<String>.empty();
}
