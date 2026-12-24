import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart' show Trans;
import 'package:solvexo_pos/app/data/services/network_printer_transport.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/transport/printer_transport.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';
import 'package:solvexo_pos/app/printing/transport/vendor_sdk_transport.dart';

/// What the user can do when a direct print is impossible or fails (the chain: system print of the PDF, then share).
enum PrintFallback { systemPrint, share }

class PrintResult {
  const PrintResult.ok() : error = null, fallbacks = const [];
  const PrintResult.failed(String this.error, {this.fallbacks = const [PrintFallback.systemPrint, PrintFallback.share]});
  final String? error;
  final List<PrintFallback> fallbacks;
  bool get ok => error == null;
}

/// Sends finished bytes to a profile's printer over the profile's route: checks Bluetooth/permission where relevant, connects (one automatic
/// retry — printers drop idle links), writes, ALWAYS disconnects. Never throws; every failure is a plain-language [PrintResult.failed] that
/// carries the fallbacks to offer. Printing is never part of a sale.
class PrintDispatcher {
  PrintDispatcher({
    PrinterTransport? bluetooth,
    PrinterTransport? ble,
    PrinterTransport? network,
    PrinterTransport? usb,
    PrinterTransport? vendor,
    PrintPlatform? platform,
    this.reconnectDelay = const Duration(milliseconds: 700),
  })  : _platform = platform ?? currentPrintPlatform(),
        _bluetooth = bluetooth ?? BluetoothPrinterTransport(),
        _network = network ?? NetworkPrinterTransport(),
        _ble = ble,
        _usb = usb,
        _vendor = vendor ?? VendorSdkTransport();

  final PrintPlatform _platform;
  final Duration reconnectDelay;
  final PrinterTransport _bluetooth;
  final PrinterTransport _network;
  PrinterTransport? _ble;
  final PrinterTransport? _usb, _vendor;

  /// Transport for a route, or null when the route is not a byte route (system print) / not possible here.
  PrinterTransport? transportFor(PrinterRoute r) {
    switch (r) {
      case PrinterRoute.network:
        return _network;
      case PrinterRoute.bluetoothClassic:
        return _platform == PrintPlatform.ios ? null : _bluetooth;
      case PrinterRoute.ble:
        return _ble ??= (_platform == PrintPlatform.android ? null : BleTransport());
      case PrinterRoute.usb:
        return _usb;
      case PrinterRoute.vendorSdk:
        return _vendor;
      case PrinterRoute.systemPrint:
        return null;
    }
  }

  static bool _usesBluetooth(PrinterRoute r) => r == PrinterRoute.bluetoothClassic || r == PrinterRoute.ble;

  Future<PrintResult> send(PrinterProfile p, List<int> bytes) => sendWith(p, () async => bytes);

  /// Like [send], but the bytes are built only AFTER the printer connected (a builder error is reported like any print failure).
  Future<PrintResult> sendWith(PrinterProfile p, Future<List<int>> Function() build) async {
    final info = RouteAvailability.of(p.route, _platform);
    if (p.route == PrinterRoute.systemPrint) {
      return const PrintResult.failed('System print prints a document (PDF), not printer commands.');
    }
    final t = transportFor(p.route);
    if (!info.available || t == null) return PrintResult.failed(info.reason ?? 'This connection is not available on this device.');
    if (p.address.isEmpty) return const PrintResult.failed('No printer selected. Pick one in Settings → Printers first.');
    final net = p.route == PrinterRoute.network;
    try {
      if (_usesBluetooth(p.route)) {
        if (!await t.bluetoothEnabled) return const PrintResult.failed('Bluetooth is turned off. Turn it on to print.');
        if (!await t.permissionGranted) return const PrintResult.failed('Bluetooth permission is needed to print. Allow it in the device settings.');
      }
      var connected = await t.connect(p.address);
      if (!connected) {
        await Future<void>.delayed(reconnectDelay);
        connected = await t.connect(p.address);
      }
      if (!connected) {
        if (t is VendorSdkTransport && t.lastProblem != null) return PrintResult.failed(t.lastProblem!.tr);
        return PrintResult.failed(net
            ? "Couldn't reach the printer at ${p.address}. Check that it is on, connected to the same Wi-Fi/network as this device, and that the IP address is right. On iPhone/iPad also allow Local Network access for this app in Settings."
            : "Couldn't reach the printer (${p.name}). Check that it is on, has paper and is in range.");
      }
      try {
        final ok = await t.write(await build());
        if (ok) return const PrintResult.ok();
        return PrintResult.failed(net
            ? 'The printer was reached but the print job was not accepted (it went offline or the connection dropped). Try again.'
            : 'The printer connected but did not accept the print job (out of paper, cover open, or it went to sleep).');
      } finally {
        await t.disconnect();
      }
    } catch (e) {
      debugPrint('printer error: ${e.runtimeType}');
      return const PrintResult.failed('Printing failed (the printer disconnected). The sale is saved — try again, or share the receipt as PDF.');
    }
  }

  /// Several jobs in a row (label batches): stops after the first failure or as soon as [shouldCancel] says so. Returns how many were sent.
  Future<({int sent, PrintResult result})> sendAll(PrinterProfile p, List<List<int>> jobs, {bool Function()? shouldCancel}) async {
    var sent = 0;
    for (final j in jobs) {
      if (shouldCancel?.call() ?? false) break;
      final r = await send(p, j);
      if (!r.ok) return (sent: sent, result: r);
      sent++;
    }
    return (sent: sent, result: const PrintResult.ok());
  }
}
