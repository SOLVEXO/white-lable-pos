/// Sunmi built-in printer / cash drawer / LCD behind [VendorSdk], on the approved `sunmi_printer_plus` package (BSD-3-Clause).
/// The vendor calls sit behind [SunmiGateway] so the adapter is tested with a fake; [PluginSunmiGateway] is the only code that touches the package.
library;

import 'dart:typed_data';

import 'package:sunmi_printer_plus/sunmi_printer_plus.dart';
import 'package:solvexo_pos/app/data/terminal/vendor_sdk.dart';

abstract class SunmiGateway {
  /// Binds to the printer service. false = this device has no usable Sunmi printer.
  Future<bool> bind();
  Future<void> escPos(List<int> bytes);
  Future<void> openDrawer();

  /// The printer's own status text (null = unknown).
  Future<String?> status();
  Future<void> lcdText(String text);
}

class PluginSunmiGateway implements SunmiGateway {
  @override
  Future<bool> bind() async => (await SunmiPrinter.bindingPrinter()) ?? false;
  @override
  Future<void> escPos(List<int> bytes) async {
    await SunmiPrinter.printRawData(Uint8List.fromList(bytes));
  }

  @override
  Future<void> openDrawer() async {
    await SunmiDrawer.openDrawer();
  }

  @override
  Future<String?> status() => SunmiConfig.getStatus();
  @override
  Future<void> lcdText(String text) async {
    await SunmiLcd.configLCD(status: SunmiLCDStatus.INIT);
    await SunmiLcd.lcdString(text, size: 24, fill: true);
  }
}

class SunmiVendorSdk implements VendorSdk {
  SunmiVendorSdk({SunmiGateway? gateway, Set<TerminalFeature>? features}) : _g = gateway ?? PluginSunmiGateway(), features = features ?? TerminalDetector.expectedFeatures(TerminalVendor.sunmi).difference({TerminalFeature.scanner, TerminalFeature.customerDisplay});
  final SunmiGateway _g;
  bool? _bound;

  @override
  TerminalVendor get vendor => TerminalVendor.sunmi;
  @override
  final Set<TerminalFeature> features;

  Future<bool> _ready() async {
    if (_bound == true) return true;
    try {
      _bound = await _g.bind();
    } catch (_) {
      _bound = false;
    }
    return _bound!;
  }

  @override
  Future<bool> printRaw(List<int> bytes) async {
    if (!features.contains(TerminalFeature.builtInPrinter)) return false;
    try {
      if (!await _ready()) return false;
      await _g.escPos(bytes);
      return true;
    } catch (_) {
      _bound = null; // the service may have restarted: bind again next time
      return false;
    }
  }

  @override
  Future<bool> openCashDrawer() async {
    if (!features.contains(TerminalFeature.cashDrawer)) return false;
    try {
      if (!await _ready()) return false;
      await _g.openDrawer();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> printerProblem() async {
    try {
      if (!await _ready()) return 'The built-in printer is not available.';
      return interpretSunmiStatus(await _g.status());
    } catch (_) {
      return null; // a status query that fails is not a reason to refuse a print
    }
  }

  /// The SDK reports its `Status` enum as text. Anything that names paper / cover / overheat / error is a problem; ready / normal / ok is not.
  static String? interpretSunmiStatus(String? raw) {
    final s = (raw ?? '').toLowerCase();
    if (s.isEmpty || s == 'null') return null;
    if (s.contains('paper')) return 'The built-in printer is out of paper.';
    if (s.contains('cover') || s.contains('open')) return 'The printer cover is open.';
    if (s.contains('overheat') || s.contains('hot')) return 'The printer is too hot — wait a moment.';
    if (s.contains('error') || s.contains('offline') || s.contains('abnormal')) return 'The built-in printer reports an error.';
    return null;
  }

  @override
  Future<bool> showOnCustomerDisplay(String line1, [String? line2]) async {
    if (!features.contains(TerminalFeature.customerDisplay)) return false;
    try {
      await _g.lcdText([line1, ?line2].join('\n'));
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Stream<String> get scans => const Stream<String>.empty();
}
