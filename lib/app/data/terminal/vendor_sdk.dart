/// L9 — Android POS terminals (Sunmi, iMin, PAX …) through ONE interface. No vendor SDK is bundled (none approved): this file holds the
/// interface, the detection of which terminal we run on, and mocks. A real SDK adapter later implements [VendorSdk] and is returned by
/// [VendorSdkRegistry]; until then the till uses its normal paths (system printing, camera / HID scanner, on-screen everything).
library;

import 'package:flutter/services.dart';
import 'package:solvexo_pos/app/data/terminal/imin_adapter.dart';
import 'package:solvexo_pos/app/data/terminal/sunmi_adapter.dart';

enum TerminalVendor { sunmi, imin, pax, newland, other, none }

/// What the terminal can do beyond a plain phone/tablet.
enum TerminalFeature { builtInPrinter, cashDrawer, scanner, customerDisplay, scale, cardReader }

abstract class VendorSdk {
  TerminalVendor get vendor;
  Set<TerminalFeature> get features;

  /// ESC/POS bytes to the built-in printer. false = could not print (the caller falls back to the normal printer path).
  Future<bool> printRaw(List<int> bytes);
  Future<bool> openCashDrawer();

  /// Null when the built-in printer is ready; else a plain-language reason ("Out of paper", "Cover open" …). Never throws.
  Future<String?> printerProblem() async => null;

  /// Text on the built-in customer-facing screen (L4 uses [features] to decide whether a secondary display exists).
  Future<bool> showOnCustomerDisplay(String line1, [String? line2]);

  /// Stream of scanned codes from the built-in scanner.
  Stream<String> get scans;
}

/// Facts about the device the app runs on (from the platform: manufacturer / brand / model, as `Build.*` reports them).
class DeviceIdentity {
  const DeviceIdentity({this.manufacturer = '', this.brand = '', this.model = ''});
  final String manufacturer, brand, model;

  /// Asks the platform (our own small Android channel). Anything but Android, or any failure, is an anonymous device.
  static Future<DeviceIdentity> read({MethodChannel channel = const MethodChannel('solvexo/device_identity')}) async {
    try {
      final m = await channel.invokeMapMethod<String, dynamic>('identity');
      if (m == null) return const DeviceIdentity();
      return DeviceIdentity(manufacturer: '${m['manufacturer'] ?? ''}', brand: '${m['brand'] ?? ''}', model: '${m['model'] ?? ''}');
    } catch (_) {
      return const DeviceIdentity();
    }
  }
}

class TerminalDetector {
  /// Detects by manufacturer / brand / model text (case-insensitive). Unknown devices are [TerminalVendor.none] — a normal phone or tablet.
  static TerminalVendor detect(DeviceIdentity d) {
    final s = '${d.manufacturer} ${d.brand} ${d.model}'.toLowerCase();
    bool any(List<String> k) => k.any(s.contains);
    if (any(['sunmi'])) return TerminalVendor.sunmi;
    if (any(['imin'])) return TerminalVendor.imin;
    if (any(['pax'])) return TerminalVendor.pax;
    if (any(['newland'])) return TerminalVendor.newland;
    // known POS-terminal model families that do not carry the maker's name
    if (RegExp(r'\b(v1s|v2s?|v2 pro|t2s?|t2 mini|p2|p2 lite|d2s?|m2|l2s?|k2)\b').hasMatch(s) && any(['woyou'])) return TerminalVendor.sunmi;
    return TerminalVendor.none;
  }

  /// The features we may use for a vendor once its SDK adapter exists (the adapter reports the real set; this is only the plan).
  static Set<TerminalFeature> expectedFeatures(TerminalVendor v) => switch (v) {
        TerminalVendor.sunmi => {TerminalFeature.builtInPrinter, TerminalFeature.scanner, TerminalFeature.customerDisplay, TerminalFeature.cashDrawer},
        TerminalVendor.imin => {TerminalFeature.builtInPrinter, TerminalFeature.scanner, TerminalFeature.customerDisplay, TerminalFeature.cashDrawer},
        TerminalVendor.pax || TerminalVendor.newland => {TerminalFeature.builtInPrinter, TerminalFeature.scanner, TerminalFeature.cardReader},
        _ => <TerminalFeature>{},
      };
}

/// A scripted terminal for tests and demos: records what it was asked to do.
class MockVendorSdk implements VendorSdk {
  MockVendorSdk({this.vendor = TerminalVendor.sunmi, Set<TerminalFeature>? features, this.printOk = true, this.problem}) : features = features ?? TerminalDetector.expectedFeatures(vendor);
  @override
  final TerminalVendor vendor;
  @override
  final Set<TerminalFeature> features;
  final bool printOk;
  final String? problem;
  final printed = <List<int>>[];
  int drawerOpens = 0;
  final display = <String>[];
  final _scan = Stream<String>.empty();
  @override
  Future<bool> printRaw(List<int> bytes) async {
    if (!printOk || !features.contains(TerminalFeature.builtInPrinter)) return false;
    printed.add(bytes);
    return true;
  }

  @override
  Future<String?> printerProblem() async => problem;

  @override
  Future<bool> openCashDrawer() async {
    if (!features.contains(TerminalFeature.cashDrawer)) return false;
    drawerOpens++;
    return true;
  }

  @override
  Future<bool> showOnCustomerDisplay(String line1, [String? line2]) async {
    if (!features.contains(TerminalFeature.customerDisplay)) return false;
    display.add([line1, ?line2].join('\n'));
    return true;
  }

  @override
  Stream<String> get scans => _scan;
}

/// Which adapter serves this device. The real adapters live in `sunmi_adapter.dart` / `imin_adapter.dart` (see [VendorSdkRegistry.standard]);
/// an ordinary phone or tablet gets "none", so every caller keeps its normal path.
class VendorSdkRegistry {
  VendorSdkRegistry({Map<TerminalVendor, VendorSdk Function()>? adapters}) : _adapters = adapters ?? const {};
  final Map<TerminalVendor, VendorSdk Function()> _adapters;

  /// The adapters shipped with the app: Sunmi and iMin (built-in printer, cash drawer, iMin vice screen). Others stay on the normal paths.
  factory VendorSdkRegistry.standard() => VendorSdkRegistry(adapters: {
        TerminalVendor.sunmi: () => SunmiVendorSdk(),
        TerminalVendor.imin: () => IminVendorSdk(),
      });

  VendorSdk? forDevice(DeviceIdentity d) {
    final v = TerminalDetector.detect(d);
    final make = _adapters[v];
    return make?.call();
  }
}

/// Print through the terminal's built-in printer when there is one, else through [fallback] — the cashier never sees the difference.
Future<bool> printWithFallback(VendorSdk? sdk, List<int> bytes, Future<bool> Function(List<int>) fallback) async {
  if (sdk != null && sdk.features.contains(TerminalFeature.builtInPrinter)) {
    try {
      if (await sdk.printRaw(bytes)) return true;
    } catch (_) {/* fall through to the normal printer */}
  }
  return fallback(bytes);
}
