import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';

/// A candidate printer, surfaced to the picker UI before connecting.
class PosPrinterOption {
  final String name;
  final String address;

  /// `bluetooth` (address = MAC / BLE id) or `network` (address = `ip:port`).
  final String kind;
  PosPrinterOption({required this.name, required this.address, this.kind = 'bluetooth'});
}

/// The bytes-level transport, behind an interface so printing can be tested without hardware.
abstract class PrinterTransport {
  Future<bool> get bluetoothEnabled;
  Future<bool> get permissionGranted;
  Future<bool> connect(String address);
  Future<bool> write(List<int> bytes);
  Future<void> disconnect();
  Future<List<PosPrinterOption>> discover();
}

/// Bluetooth Classic (SPP) on Android; on iOS the same plugin speaks Bluetooth Low Energy (CoreBluetooth) — see [BleTransport].
class BluetoothPrinterTransport implements PrinterTransport {
  @override
  Future<bool> get bluetoothEnabled => PrintBluetoothThermal.bluetoothEnabled;
  @override
  Future<bool> get permissionGranted => PrintBluetoothThermal.isPermissionBluetoothGranted;
  @override
  Future<bool> connect(String address) => PrintBluetoothThermal.connect(macPrinterAddress: address);
  @override
  Future<bool> write(List<int> bytes) => PrintBluetoothThermal.writeBytes(bytes);
  @override
  Future<void> disconnect() async {
    await PrintBluetoothThermal.disconnect;
  }

  @override
  Future<List<PosPrinterOption>> discover() async {
    final devices = await PrintBluetoothThermal.pairedBluetooths;
    return devices.map((d) => PosPrinterOption(name: d.name, address: d.macAdress)).toList();
  }
}

/// BLE. `print_bluetooth_thermal` implements BLE on iOS only (its "paired list" there is a scan of nearby devices); on Android the
/// plugin is Classic-only, so BLE there is [UnsupportedTransport] until a BLE package is approved.
class BleTransport extends BluetoothPrinterTransport {
  @override
  Future<List<PosPrinterOption>> discover() async {
    final devices = await PrintBluetoothThermal.pairedBluetooths;
    return devices.map((d) => PosPrinterOption(name: d.name, address: d.macAdress, kind: 'ble')).toList();
  }
}

/// A route that exists in the model but cannot run yet (USB, vendor SDKs, BLE on Android): never connects, says why.
class UnsupportedTransport implements PrinterTransport {
  const UnsupportedTransport(this.reason);
  final String reason;
  @override
  Future<bool> get bluetoothEnabled async => true;
  @override
  Future<bool> get permissionGranted async => true;
  @override
  Future<bool> connect(String address) async => false;
  @override
  Future<bool> write(List<int> bytes) async => false;
  @override
  Future<void> disconnect() async {}
  @override
  Future<List<PosPrinterOption>> discover() async => const [];
}

/// Vendor built-in printers (Sunmi, iMin …). INTERFACE ONLY — implementing it needs the vendor SDK, which needs approval.
abstract class VendorSdkPrinter {
  String get vendor;
  Future<bool> get available;
  Future<bool> printBytes(List<int> escPos);
}
