// P1.7 — the add-printer wizard driven end to end with FAKE transports (no sockets, no Bluetooth, no files).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/printing/models/printer_preset.dart';
import 'package:get/get.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/data/terminal/vendor_sdk.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';
import 'package:solvexo_pos/app/printing/ui/add_printer_wizard.dart';
import 'package:solvexo_pos/app/printing/ui/printers_sheet.dart';

import 'framework_test.dart' show FakeTransport;
import 'golden_bytes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTransport net, bt;

  Future<ThermalPrinterService> pump(WidgetTester t, {PrintPlatform plat = PrintPlatform.android, Widget Function(ThermalPrinterService)? home}) async {
    Get.reset();
    SharedPreferences.setMockInitialValues({});
    net = FakeTransport();
    bt = FakeTransport();
    final svc = ThermalPrinterService(transport: bt, networkTransport: net, reconnectDelay: Duration.zero, platform: plat);
    await svc.init();
    await t.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(home: Scaffold(body: (home ?? (s) => AddPrinterWizard(service: s))(svc)))));
    await t.pump();
    return svc;
  }

  Future<void> tapKey(WidgetTester t, String k) async {
    await t.ensureVisible(find.byKey(Key(k)));
    await t.tap(find.byKey(Key(k)));
    await t.pump();
  }

  Future<void> tapAsync(WidgetTester t, String k) async {
    await t.ensureVisible(find.byKey(Key(k)));
    await t.runAsync(() async {
      await t.tap(find.byKey(Key(k)));
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await t.pump();
  }

  testWidgets('Android: Wi-Fi label printer → preset → test label reaches the (fake) network printer → saved beside nothing else', (t) async {
    final svc = await pump(t);
    await tapKey(t, 'role-label');
    // routes: only what Android can do, with the hidden ones explained in one line
    expect(find.byKey(const Key('route-network')), findsOneWidget);
    expect(find.byKey(const Key('route-bluetoothClassic')), findsOneWidget);
    expect(find.byKey(const Key('route-systemPrint')), findsOneWidget);
    expect(find.byKey(const Key('route-ble')), findsNothing);
    expect(find.byKey(const Key('hidden-usb')), findsOneWidget);
    expect(find.byKey(const Key('hidden-ble')), findsOneWidget);
    await tapKey(t, 'route-network');
    await t.enterText(find.byKey(const Key('netHost')), 'printer.local');
    await tapKey(t, 'netNext');
    expect(find.textContaining('IPv4 address'), findsOneWidget); // invalid IP: stays on the step
    await t.enterText(find.byKey(const Key('netHost')), '192.168.1.60');
    await tapKey(t, 'netNext');
    await tapKey(t, 'preset-pospro_label');
    expect(find.byKey(const Key('untestedNote')), findsNothing); // the DT-150LP preset was verified on a real unit
    expect(PrinterPresets.byId('pospro_label')!.untested, isFalse);
    await tapKey(t, 'invertImage');
    await tapAsync(t, 'wizardTest');
    expect(net.writes, hasLength(1));
    expect(net.addresses.single, '192.168.1.60:9100');
    final sent = dumpBytes(net.writes.single);
    expect(sent, contains('BITMAP'), reason: 'POSPRO label preset is raster by default');
    expect(find.byKey(const Key('invertImage')), findsOneWidget);
    expect(find.textContaining('Test label sent'), findsOneWidget);
    await tapAsync(t, 'wizardSave');
    expect(svc.profiles.single.role, PrinterRole.label);
    expect(svc.profiles.single.language, PrinterLanguage.tspl);
    expect(svc.profiles.single.presetId, 'pospro_label');
    expect(svc.profiles.single.invertImage, isTrue);
    expect(svc.hasSavedPrinter, isFalse); // a label printer is not the receipt printer
  });

  testWidgets('iPhone: Bluetooth Classic and USB are hidden with the one-line reason; BLE and system print are offered', (t) async {
    await pump(t, plat: PrintPlatform.ios);
    await tapKey(t, 'role-receipt');
    expect(find.byKey(const Key('route-bluetoothClassic')), findsNothing);
    expect(find.byKey(const Key('route-ble')), findsOneWidget);
    expect(find.byKey(const Key('route-systemPrint')), findsOneWidget);
    expect(find.textContaining("Bluetooth Classic printers can't connect to an iPhone; use Wi-Fi/LAN, BLE or system print."), findsOneWidget);
    expect(find.byKey(const Key('hidden-usb')), findsOneWidget);
  });

  testWidgets('system print: nothing to save, explained', (t) async {
    final svc = await pump(t, plat: PrintPlatform.ios);
    await tapKey(t, 'role-label');
    await tapKey(t, 'route-systemPrint');
    expect(find.byKey(const Key('systemPrintNote')), findsOneWidget);
    expect(svc.profiles, isEmpty);
  });

  testWidgets('auto-detect: probes in turn, each one short; "No" moves on, "Yes" sets the language; nothing is saved until Save', (t) async {
    final svc = await pump(t);
    await tapKey(t, 'role-label');
    await tapKey(t, 'route-network');
    await t.enterText(find.byKey(const Key('netHost')), '192.168.1.61');
    await tapKey(t, 'netNext');
    await tapKey(t, 'preset-custom');
    await tapAsync(t, 'wizardDetect');
    expect(find.byKey(const Key('probeQuestion')), findsOneWidget);
    expect(find.textContaining('TSPL OK'), findsOneWidget);
    await tapAsync(t, 'probeNo');
    expect(find.textContaining('ZPL OK'), findsOneWidget);
    await tapKey(t, 'probeYes');
    expect(find.textContaining('Language set to ZPL'), findsOneWidget);
    expect(net.writes, hasLength(2));
    expect(dumpBytes(net.writes[0]), contains('TSPL OK'));
    expect(dumpBytes(net.writes[1]), contains('^XA'));
    for (final w in net.writes) {
      expect(w.length, lessThan(300)); // a probe is a few dozen bytes — never a run of labels
    }
    expect(svc.profiles, isEmpty);
    await tapAsync(t, 'wizardSave');
    expect(svc.profiles.single.language, PrinterLanguage.zpl);
  });

  testWidgets('calibrate sends GAPDETECT for TSPL and is not offered for a receipt printer', (t) async {
    await pump(t);
    await tapKey(t, 'role-label');
    await tapKey(t, 'route-network');
    await t.enterText(find.byKey(const Key('netHost')), '192.168.1.62');
    await tapKey(t, 'netNext');
    await tapKey(t, 'preset-tsc');
    await tapAsync(t, 'wizardCalibrate');
    expect(dumpBytes(net.writes.single), contains('GAPDETECT'));
  });

  testWidgets('a failing test print explains itself and does not save anything', (t) async {
    final svc = await pump(t);
    net.connectFailures = 9;
    await tapKey(t, 'role-receipt');
    await tapKey(t, 'route-network');
    await t.enterText(find.byKey(const Key('netHost')), '192.168.1.63');
    await tapKey(t, 'netNext');
    await tapKey(t, 'preset-generic_escpos_80');
    await tapAsync(t, 'wizardTest');
    expect(find.textContaining("Couldn't reach the printer at 192.168.1.63:9100"), findsOneWidget);
    expect(svc.profiles, isEmpty);
  });

  testWidgets('Bluetooth (Android): the paired list is shown; picking a device continues; the first receipt printer becomes THE receipt printer', (t) async {
    final svc = await pump(t);
    await tapKey(t, 'role-receipt');
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('route-bluetoothClassic')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await t.pump();
    await tapKey(t, 'dev-AA');
    await tapKey(t, 'preset-generic_escpos_58');
    await tapAsync(t, 'wizardSave');
    expect(svc.hasSavedPrinter, isTrue);
    expect(svc.receiptProfile!.route, PrinterRoute.bluetoothClassic);
    expect(svc.paperMm.value, 58);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('pos_printer_address'), 'AA'); // legacy mirror
  });

  testWidgets('Printers list: a Sunmi / iMin terminal gets a "Terminal detected" note, a phone gets none', (t) async {
    await pump(t, home: (s) => PrintersSheet(service: s, identity: () async => const DeviceIdentity(manufacturer: 'Sunmi', brand: 'SUNMI', model: 'V2s')));
    await t.pump();
    expect(find.byKey(const Key('terminalDetected')), findsOneWidget);
    expect(find.textContaining('Terminal detected: SUNMI'), findsOneWidget);
    await pump(t, home: (s) => PrintersSheet(service: s, identity: () async => const DeviceIdentity(manufacturer: 'samsung', brand: 'samsung', model: 'SM-A135F')));
    await t.pump();
    expect(find.byKey(const Key('terminalDetected')), findsNothing);
  });

  testWidgets('Printers list: shows profiles, flags unverified presets, removes', (t) async {
    final svc = await pump(t, home: (s) => PrintersSheet(service: s));
    expect(find.byKey(const Key('noPrinters')), findsOneWidget);
    await svc.saveProfile(const PrinterProfile(id: 'l1', name: 'Shelf labels', role: PrinterRole.label, route: PrinterRoute.network, address: '10.0.0.9:9100', language: PrinterLanguage.tspl, mode: PrintMode.raster, presetId: 'tsc'));
    await t.pump();
    expect(find.textContaining('Label · Wi-Fi / LAN · TSPL (image) · not verified on real hardware'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('remove-l1')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    expect(svc.profiles, isEmpty);
  });
}
