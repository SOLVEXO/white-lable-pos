import 'dart:io';

import 'package:solvexo_pos/app/data/terminal/built_in_terminal.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';

enum PrintPlatform { android, ios, other }

PrintPlatform currentPrintPlatform() => Platform.isAndroid ? PrintPlatform.android : (Platform.isIOS ? PrintPlatform.ios : PrintPlatform.other);

/// Whether a route can be used on a platform, and if not the one-line reason the wizard shows.
class RouteInfo {
  const RouteInfo(this.route, this.available, this.title, {this.reason, this.needsApproval = false});
  final PrinterRoute route;
  final bool available;
  final String title;

  /// Why it is hidden / unavailable (one line, plain language).
  final String? reason;

  /// Possible in principle but its package/SDK has not been approved yet — the wizard says so.
  final bool needsApproval;
}

class RouteAvailability {
  RouteAvailability._();

  static RouteInfo of(PrinterRoute r, PrintPlatform p) {
    final ios = p == PrintPlatform.ios;
    switch (r) {
      case PrinterRoute.network:
        return const RouteInfo(PrinterRoute.network, true, 'Wi-Fi / LAN (IP address)');
      case PrinterRoute.bluetoothClassic:
        return ios
            ? const RouteInfo(PrinterRoute.bluetoothClassic, false, 'Bluetooth (paired)',
                reason: "Bluetooth Classic printers can't connect to an iPhone; use Wi-Fi/LAN, BLE or system print.")
            : const RouteInfo(PrinterRoute.bluetoothClassic, true, 'Bluetooth (paired)');
      case PrinterRoute.ble:
        return p == PrintPlatform.android
            ? const RouteInfo(PrinterRoute.ble, false, 'Bluetooth Low Energy',
                reason: 'BLE printing on Android needs a Bluetooth LE package that has not been approved yet; use a paired Bluetooth, Wi-Fi/LAN or system print.', needsApproval: true)
            : const RouteInfo(PrinterRoute.ble, true, 'Bluetooth Low Energy');
      case PrinterRoute.usb:
        return ios
            ? const RouteInfo(PrinterRoute.usb, false, 'USB', reason: "iPhones and iPads can't talk to USB printers directly; use Wi-Fi/LAN, BLE or system print.")
            : const RouteInfo(PrinterRoute.usb, false, 'USB', reason: 'USB printing on Android needs approval (a USB serial package has not been added yet).', needsApproval: true);
      case PrinterRoute.systemPrint:
        return RouteInfo(PrinterRoute.systemPrint, true, ios ? 'AirPrint / system print' : 'System print service');
      case PrinterRoute.vendorSdk:
        if (p == PrintPlatform.android && BuiltInTerminal.hasPrinter) {
          return RouteInfo(PrinterRoute.vendorSdk, true, 'Built-in printer (${BuiltInTerminal.vendorName})');
        }
        return const RouteInfo(PrinterRoute.vendorSdk, false, 'Built-in printer (Sunmi / iMin …)',
            reason: 'This device has no built-in Sunmi or iMin printer; use Wi-Fi/LAN, Bluetooth or system print.');
    }
  }

  static List<RouteInfo> all(PrintPlatform p) => [for (final r in PrinterRoute.values) of(r, p)];

  /// Routes the wizard offers as choices on this platform (for [role]: system print can't drive a label printer's raw language, but
  /// it prints a PDF/sticker sheet, so it is offered for every role).
  static List<RouteInfo> usable(PrintPlatform p) => [for (final i in all(p)) if (i.available) i];

  /// The hidden routes with their one-line explanation.
  static List<RouteInfo> hidden(PrintPlatform p) => [for (final i in all(p)) if (!i.available) i];
}
