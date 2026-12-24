import 'package:solvexo_pos/app/data/terminal/vendor_sdk.dart';

/// The built-in hardware of THIS device (a Sunmi or iMin terminal), found once at start-up. `sdk` is null on an ordinary phone or tablet,
/// so every caller keeps its normal path. Detection never throws.
class BuiltInTerminal {
  BuiltInTerminal._();

  static VendorSdk? sdk;

  /// Reads the device identity and asks the registry for its adapter. Safe to call more than once.
  static Future<VendorSdk?> detect({VendorSdkRegistry? registry, Future<DeviceIdentity> Function()? identity}) async {
    try {
      final id = await (identity ?? DeviceIdentity.read)();
      sdk = (registry ?? VendorSdkRegistry.standard()).forDevice(id);
    } catch (_) {
      sdk = null;
    }
    return sdk;
  }

  static bool get hasPrinter => sdk?.features.contains(TerminalFeature.builtInPrinter) ?? false;
  static bool get hasDrawer => sdk?.features.contains(TerminalFeature.cashDrawer) ?? false;

  /// "Sunmi" / "iMin" for the wizard.
  static String get vendorName => switch (sdk?.vendor) { TerminalVendor.sunmi => 'Sunmi', TerminalVendor.imin => 'iMin', _ => '' };

  /// Tests only.
  static void reset() {
    sdk = null;
  }
}
