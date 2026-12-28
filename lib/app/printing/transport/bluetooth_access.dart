import 'dart:io' show Platform;

import 'package:permission_handler/permission_handler.dart';

/// Where the Bluetooth permission stands after asking.
enum BtAccess {
  granted,

  /// refused this time — asking again shows the system prompt again
  denied,

  /// refused with "don't ask again" (or blocked by policy): only the app's Settings page can change it
  blocked,
}

/// Asks for the permission a Bluetooth printer needs. Android 12+: BLUETOOTH_SCAN + BLUETOOTH_CONNECT (nearby devices); older Android declares
/// them in the manifest (granted at install, no prompt; the paired-printer list needs no location). iOS asks by itself when the plugin first
/// touches Bluetooth. Behind an interface so the wizard is testable without a device.
abstract class BluetoothAccess {
  Future<BtAccess> request();
  Future<void> openSettings();
}

class DeviceBluetoothAccess implements BluetoothAccess {
  const DeviceBluetoothAccess();

  @override
  Future<BtAccess> request() async {
    if (!Platform.isAndroid) return BtAccess.granted;
    final perms = [Permission.bluetoothScan, Permission.bluetoothConnect];
    final res = await perms.request();
    final all = res.values;
    if (all.every((s) => s.isGranted || s.isLimited)) return BtAccess.granted;
    if (all.any((s) => s.isPermanentlyDenied || s.isRestricted)) return BtAccess.blocked;
    // Android reports a "denied twice" permission as plain `denied` and shows no dialog: after a refusal the system still offers a rationale only
    // while it WOULD ask again — no rationale after a denial means it will not, so only Settings can change it.
    for (final p in perms) {
      if (!(res[p]?.isGranted ?? false) && !await p.shouldShowRequestRationale) return BtAccess.blocked;
    }
    return BtAccess.denied;
  }

  @override
  Future<void> openSettings() async {
    await openAppSettings();
  }
}

final RegExp _notPrinter = RegExp(r'(airpods|buds|headphone|headset|earphone|earbud|speaker|soundbar|watch|band|fit|car|tv|keyboard|mouse|galaxy|iphone|ipad|pixel|jbl|bose|sony|beats|jabra|mi smart|oppo|vivo|realme|infinix|tecno|redmi)', caseSensitive: false);
final RegExp _printerHint = RegExp(
  r'(print|pos|receipt|label|thermal|ticket|barcode|dt[-_ ]?\d|tsp|tsc|xp[-_ ]?\d|zj[-_ ]?\d|mtp|rpp|mht|pt[-_ ]?\d|spp|bt[-_ ]?\d|gprinter|munbyn|hprt|bixolon|epson|zebra|star|sunmi|rongta|xprinter|goojprt|netum|citizen|brother|godex|argox|sewoo|snbc|cashino|hoin|jolimark|iposprinter|bluetooth printer|\bqr\d)',
  caseSensitive: false,
);

/// A paired device that is probably a printer, judged by its name: shown first, the rest sits behind "Show all devices".
bool isLikelyPrinter(String name) {
  final n = name.trim();
  if (n.isEmpty) return false;
  if (_notPrinter.hasMatch(n) && !_printerHint.hasMatch(n)) return false;
  return _printerHint.hasMatch(n);
}
