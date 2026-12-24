// P1.7 — profiles, migration, presets, platform route filtering, the dispatcher + fallback chain, the service as a facade.

import 'dart:typed_data';

import 'package:solvexo_pos/app/data/terminal/built_in_terminal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/printing/models/printer_preset.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/pdf_fallback.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/printer_profile_store.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';

class FakeTransport implements PrinterTransport {
  FakeTransport({this.enabled = true, this.granted = true, this.writeOk = true, this.connectFailures = 0});
  bool enabled, granted, writeOk;
  int connectFailures, connects = 0, disconnects = 0;
  final writes = <List<int>>[];
  final addresses = <String>[];
  @override
  Future<bool> get bluetoothEnabled async => enabled;
  @override
  Future<bool> get permissionGranted async => granted;
  @override
  Future<bool> connect(String address) async {
    connects++;
    addresses.add(address);
    if (connectFailures > 0) {
      connectFailures--;
      return false;
    }
    return true;
  }

  @override
  Future<bool> write(List<int> bytes) async {
    writes.add(bytes);
    return writeOk;
  }

  @override
  Future<void> disconnect() async => disconnects++;
  @override
  Future<List<PosPrinterOption>> discover() async => [PosPrinterOption(name: 'X', address: 'AA')];
}

PrinterProfile _p(PrinterRoute r, {String address = 'AA:BB', PrinterRole role = PrinterRole.receipt}) => PrinterProfile(id: 'x', name: 'Test', route: r, address: address, role: role);

PrintDispatcher _d(PrintPlatform plat, {FakeTransport? bt, FakeTransport? net, FakeTransport? ble}) =>
    PrintDispatcher(bluetooth: bt ?? FakeTransport(), network: net ?? FakeTransport(), ble: ble, platform: plat, reconnectDelay: Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PrinterProfile', () {
    test('JSON round-trips every field', () {
      const p = PrinterProfile(
          id: 'a', name: 'Label', role: PrinterRole.label, route: PrinterRoute.ble, address: 'id1', language: PrinterLanguage.zpl, mode: PrintMode.raster, widthMm: 50, heightMm: 30,
          dpi: 300, gapMm: 3, blackMark: true, cutter: false, drawerKick: true, copies: 2, darkness: 12, speed: 3, codePage: 'CP1252', presetId: 'zebra');
      final back = PrinterProfile.fromJson(p.toJson())!;
      expect(back.toJson(), p.toJson());
      expect(back.widthDots, 591); // 50 mm @ 300 dpi
    });
    test('tolerant: unknown enum values / out-of-range numbers fall back or clamp; no id → rejected', () {
      final p = PrinterProfile.fromJson({'id': 'a', 'role': 'bogus', 'route': 7, 'language': null, 'widthMm': 99999, 'copies': -3, 'dpi': 150})!;
      expect(p.role, PrinterRole.receipt);
      expect(p.language, PrinterLanguage.escpos);
      expect(p.widthMm, 300);
      expect(p.copies, 1);
      expect(p.dpi, 203);
      expect(PrinterProfile.fromJson({'name': 'no id'}), isNull);
      expect(PrinterProfile.decodeList('not json'), isEmpty);
      expect(PrinterProfile.decodeList('[1,{"id":"ok"}]').single.id, 'ok');
    });
  });

  group('presets', () {
    test('the nine requested brands exist, are data, and are all "untested" until real hardware says otherwise', () {
      final ids = PrinterPresets.all.map((e) => e.id).toSet();
      expect(ids.length, PrinterPresets.all.length);
      for (final id in ['generic_escpos_58', 'generic_escpos_80', 'epson_tm', 'xprinter_receipt', 'xprinter_label', 'pospro_receipt', 'pospro_label', 'tsc', 'zebra', 'cpcl_portable']) {
        expect(ids, contains(id));
      }
      expect(PrinterPresets.all.where((p) => p.id != 'pospro_label').every((p) => p.untested), isTrue); // the POSPRO label preset (DT-150LP) is verified on a real unit
    });
    test('label presets are raster by default; receipt presets are ESC/POS native', () {
      for (final p in PrinterPresets.forRole(PrinterRole.label)) {
        expect(p.mode, PrintMode.raster);
        expect(p.language, isNot(PrinterLanguage.escpos));
      }
      for (final p in PrinterPresets.forRole(PrinterRole.receipt)) {
        expect(p.language, PrinterLanguage.escpos);
      }
      expect(PrinterPresets.forRole(PrinterRole.kitchen), PrinterPresets.forRole(PrinterRole.receipt));
    });
    test('toProfile carries language/size/dpi and remembers the preset', () {
      final pr = PrinterPresets.byId('zebra')!.toProfile(id: 'n', name: 'Z', address: '10.0.0.5:9100');
      expect(pr.language, PrinterLanguage.zpl);
      expect(pr.isLabel, isTrue);
      expect(pr.presetId, 'zebra');
    });
  });

  group('platform route filtering', () {
    test('iPhone: Classic and USB hidden WITH a one-line reason; network, BLE and system print offered', () {
      final usable = RouteAvailability.usable(PrintPlatform.ios).map((e) => e.route).toSet();
      expect(usable, {PrinterRoute.network, PrinterRoute.ble, PrinterRoute.systemPrint});
      final h = {for (final i in RouteAvailability.hidden(PrintPlatform.ios)) i.route: i.reason!};
      expect(h[PrinterRoute.bluetoothClassic], "Bluetooth Classic printers can't connect to an iPhone; use Wi-Fi/LAN, BLE or system print.");
      expect(h[PrinterRoute.usb], contains("can't talk to USB"));
      expect(h.values.every((r) => !r.contains('\n')), isTrue);
    });
    test('Android phone: Classic, network, system print offered; BLE / USB hidden and flagged "needs approval"; built-in printer hidden (no terminal)', () {
      BuiltInTerminal.reset();
      expect(RouteAvailability.usable(PrintPlatform.android).map((e) => e.route).toSet(), {PrinterRoute.network, PrinterRoute.bluetoothClassic, PrinterRoute.systemPrint});
      final v = RouteAvailability.of(PrinterRoute.vendorSdk, PrintPlatform.android);
      expect(v.available, isFalse);
      expect(v.reason, contains('no built-in'));
      for (final r in [PrinterRoute.ble, PrinterRoute.usb]) {
        final i = RouteAvailability.of(r, PrintPlatform.android);
        expect(i.available, isFalse);
        expect(i.needsApproval, isTrue, reason: '$r');
        expect(i.reason, isNotEmpty);
      }
    });
    test('network and system print are possible everywhere', () {
      for (final p in PrintPlatform.values) {
        expect(RouteAvailability.of(PrinterRoute.network, p).available, isTrue);
        expect(RouteAvailability.of(PrinterRoute.systemPrint, p).available, isTrue);
      }
    });
  });

  group('migration of the single printer', () {
    Future<List<PrinterProfile>> migrate(Map<String, Object> prefs) async {
      SharedPreferences.setMockInitialValues(prefs);
      return PrinterProfileStore().loadMigrating();
    }

    test('a Bluetooth printer becomes the receipt profile with its paper / copies / drawer', () async {
      final l = await migrate({'pos_printer_address': 'AA:BB', 'pos_printer_name': 'BT', 'pos_printer_paper_mm': '58', 'pos_printer_copies': '2', 'pos_printer_drawer_kick': '1'});
      final p = l.single;
      expect((p.id, p.role, p.route, p.address, p.name, p.widthMm, p.copies, p.drawerKick, p.language, p.mode), ('receipt-main', PrinterRole.receipt, PrinterRoute.bluetoothClassic, 'AA:BB', 'BT', 58, 2, true, PrinterLanguage.escpos, PrintMode.native));
    });
    test('a network printer keeps its ip:port', () async {
      final l = await migrate({'pos_printer_address': '192.168.1.50:9100', 'pos_printer_name': 'Net', 'pos_printer_kind': 'network'});
      expect((l.single.route, l.single.address), (PrinterRoute.network, '192.168.1.50:9100'));
    });
    test('runs once: no printer → nothing, and a later profile list is never overwritten; legacy keys stay', () async {
      expect(await migrate({}), isEmpty);
      final store = PrinterProfileStore();
      await store.save([_p(PrinterRoute.network)]);
      expect((await store.loadMigrating()).single.id, 'x');
    });
    test('migrating keeps the legacy keys (an older build still finds its printer)', () async {
      SharedPreferences.setMockInitialValues({'pos_printer_address': 'AA:BB', 'pos_printer_name': 'BT'});
      await PrinterProfileStore().loadMigrating();
      expect((await SharedPreferences.getInstance()).getString('pos_printer_address'), 'AA:BB');
    });
  });

  group('dispatcher: routes and the fallback chain', () {
    test('network goes through the network transport only; success disconnects', () async {
      final net = FakeTransport(), bt = FakeTransport();
      final r = await _d(PrintPlatform.android, net: net, bt: bt).send(_p(PrinterRoute.network, address: '10.0.0.5:9100'), [1, 2, 3]);
      expect(r.ok, isTrue);
      expect(net.writes.single, [1, 2, 3]);
      expect(net.disconnects, 1);
      expect(bt.connects, 0);
    });
    test('Bluetooth off / permission missing → plain message, nothing connects, fallbacks offered', () async {
      final off = FakeTransport(enabled: false);
      var r = await _d(PrintPlatform.android, bt: off).send(_p(PrinterRoute.bluetoothClassic), [1]);
      expect(r.error, contains('Bluetooth is turned off'));
      expect(r.fallbacks, [PrintFallback.systemPrint, PrintFallback.share]);
      expect(off.connects, 0);
      r = await _d(PrintPlatform.android, bt: FakeTransport(granted: false)).send(_p(PrinterRoute.bluetoothClassic), [1]);
      expect(r.error, contains('permission'));
    });
    test('one automatic retry, then a message naming the printer; write refusal is reported; disconnect always runs', () async {
      final flaky = FakeTransport(connectFailures: 1);
      expect((await _d(PrintPlatform.android, bt: flaky).send(_p(PrinterRoute.bluetoothClassic), [9])).ok, isTrue);
      expect(flaky.connects, 2);
      final dead = FakeTransport(connectFailures: 5);
      final r = await _d(PrintPlatform.android, bt: dead).send(_p(PrinterRoute.bluetoothClassic), [9]);
      expect(r.error, contains('Test'));
      expect(dead.connects, 2);
      final refuses = FakeTransport(writeOk: false);
      expect((await _d(PrintPlatform.android, bt: refuses).send(_p(PrinterRoute.bluetoothClassic), [9])).error, contains('did not accept'));
      expect(refuses.disconnects, 1);
    });
    test('Bluetooth Classic on iPhone is refused with the one-line reason, without touching any transport', () async {
      final bt = FakeTransport();
      final r = await _d(PrintPlatform.ios, bt: bt).send(_p(PrinterRoute.bluetoothClassic), [1]);
      expect(r.error, contains("can't connect to an iPhone"));
      expect(r.fallbacks, isNotEmpty);
      expect(bt.connects, 0);
    });
    test('BLE: works on iPhone through its transport; on Android it says it needs approval', () async {
      final ble = FakeTransport();
      expect((await _d(PrintPlatform.ios, ble: ble).send(_p(PrinterRoute.ble), [1])).ok, isTrue);
      expect(ble.writes, hasLength(1));
      final r = await _d(PrintPlatform.android).send(_p(PrinterRoute.ble), [1]);
      expect(r.error, contains('has not been approved'));
    });
    test('USB is a stub that says so (and offers the fallbacks); the built-in printer on a phone says there is none', () async {
      BuiltInTerminal.reset();
      final u = await _d(PrintPlatform.android).send(_p(PrinterRoute.usb), [1]);
      expect(u.ok, isFalse);
      expect(u.error, contains('approv'));
      expect(u.fallbacks, contains(PrintFallback.systemPrint));
      final v = await _d(PrintPlatform.android).send(_p(PrinterRoute.vendorSdk), [1]);
      expect(v.ok, isFalse);
      expect(v.error, contains('no built-in'));
      expect(v.fallbacks, contains(PrintFallback.systemPrint));
    });
    test('system print is not a bytes route', () async {
      final r = await _d(PrintPlatform.ios).send(_p(PrinterRoute.systemPrint, address: ''), [1]);
      expect(r.error, contains('PDF'));
      expect(r.fallbacks, contains(PrintFallback.systemPrint));
    });
    test('a builder that throws is a failed print, not an exception', () async {
      final net = FakeTransport();
      final r = await _d(PrintPlatform.android, net: net).sendWith(_p(PrinterRoute.network, address: '10.0.0.5:9100'), () async => throw StateError('boom'));
      expect(r.ok, isFalse);
      expect(net.disconnects, 1);
    });
    test('sendAll stops at the first failure and when cancelled; reports how many were sent', () async {
      final net = FakeTransport();
      final d = _d(PrintPlatform.android, net: net);
      final prof = _p(PrinterRoute.network, address: '10.0.0.5:9100');
      var n = 0;
      final cancelled = await d.sendAll(prof, [[1], [2], [3], [4]], shouldCancel: () => n++ >= 2);
      expect(cancelled.sent, 2);
      expect(net.writes, hasLength(2));
      final failing = FakeTransport(writeOk: false);
      final f = await _d(PrintPlatform.android, net: failing).sendAll(prof, [[1], [2]]);
      expect((f.sent, f.result.ok), (0, false));
      expect(failing.writes, hasLength(1));
    });
    test('PDF fallbacks: system print, then share — injected, and an exception becomes a message', () async {
      final log = <String>[];
      final out = PdfFallbackOutput(systemPrint: (pdf, n) async { log.add('print:$n:${pdf.length}'); return true; }, share: (pdf, n) async => log.add('share:$n'));
      expect(await out.run(PrintFallback.systemPrint, Uint8List(3), 'Receipt'), isNull);
      expect(await out.run(PrintFallback.share, Uint8List(3), 'Receipt'), isNull);
      expect(log, ['print:Receipt:3', 'share:Receipt']);
      final bad = PdfFallbackOutput(systemPrint: (_, __) async => throw Exception('x'), share: (_, __) async => throw Exception('y'));
      expect(await bad.run(PrintFallback.systemPrint, Uint8List(1), 'n'), contains('print dialog'));
      expect(await bad.run(PrintFallback.share, Uint8List(1), 'n'), contains('share sheet'));
    });
  });

  group('ThermalPrinterService as a facade over profiles', () {
    Future<ThermalPrinterService> make(Map<String, Object> prefs, {PrintPlatform plat = PrintPlatform.android, FakeTransport? bt, FakeTransport? net}) async {
      SharedPreferences.setMockInitialValues(prefs);
      final s = ThermalPrinterService(transport: bt ?? FakeTransport(), networkTransport: net ?? FakeTransport(), reconnectDelay: Duration.zero, platform: plat);
      await s.init();
      return s;
    }

    test('today\'s printer appears as the receipt profile and the legacy values are unchanged', () async {
      final s = await make({'pos_printer_address': 'AA:BB', 'pos_printer_name': 'BT', 'pos_printer_paper_mm': '58'});
      expect(s.receiptProfile!.address, 'AA:BB');
      expect((s.hasSavedPrinter, s.savedPrinterName.value, s.paperMm.value, s.isNetworkPrinter), (true, 'BT', 58, false));
    });
    test('the same saved Bluetooth printer on an iPhone is a BLE profile (the only Bluetooth iOS has)', () async {
      final s = await make({'pos_printer_address': 'AA:BB'}, plat: PrintPlatform.ios);
      expect(s.receiptProfile!.route, PrinterRoute.ble);
    });
    test('selectPrinter creates the profile AND keeps mirroring the legacy keys; forget removes both', () async {
      final s = await make({});
      await s.selectNetworkPrinter(name: 'Till', host: '192.168.1.50');
      expect(s.receiptProfile!.route, PrinterRoute.network);
      expect(s.profiles, hasLength(1));
      final prefs = await SharedPreferences.getInstance();
      expect((prefs.getString('pos_printer_address'), prefs.getString('pos_printer_kind')), ('192.168.1.50:9100', 'network'));
      expect(PrinterProfile.decodeList(prefs.getString(PrinterProfileStore.key)).single.address, '192.168.1.50:9100');
      await s.forgetPrinter();
      expect(s.profiles, isEmpty);
      expect(s.hasSavedPrinter, isFalse);
      expect(prefs.getString('pos_printer_address'), isNull);
    });
    test('changing paper / copies / drawer updates the receipt profile too', () async {
      final s = await make({'pos_printer_address': 'AA:BB'});
      await s.setPaperMm(58);
      await s.setCopies(3);
      await s.setKickDrawer(true);
      expect((s.receiptProfile!.widthMm, s.receiptProfile!.copies, s.receiptProfile!.drawerKick), (58, 3, true));
    });
    test('several printers: a label printer is added beside the receipt printer and never replaces it', () async {
      final s = await make({'pos_printer_address': 'AA:BB', 'pos_printer_name': 'BT'});
      await s.saveProfile(PrinterPresets.byId('xprinter_label')!.toProfile(id: s.newProfileId(), name: 'Labels', address: '10.0.0.9:9100'));
      expect(s.profiles, hasLength(2));
      expect(s.savedPrinterName.value, 'BT');
      expect(s.profileFor(PrinterRole.label)!.name, 'Labels');
      expect(s.profileFor(PrinterRole.receipt)!.name, 'BT');
      await s.removeProfile(s.profileFor(PrinterRole.label)!.id);
      expect(s.profiles, hasLength(1));
    });
    test('kitchen role uses the receipt printer unless a kitchen printer exists', () async {
      final s = await make({'pos_printer_address': 'AA:BB'});
      expect(s.profileFor(PrinterRole.kitchen)!.id, s.receiptProfile!.id);
      await s.saveProfile(_p(PrinterRoute.network, address: '10.0.0.7:9100', role: PrinterRole.kitchen).copyWith(name: 'Kitchen'));
      expect(s.profileFor(PrinterRole.kitchen)!.name, 'Kitchen');
    });
    test('a failing print never throws: it is a message (and with no printer, a pointer to Settings)', () async {
      final s = await make({});
      expect(await s.printTest(), contains('No printer selected'));
      final s2 = await make({'pos_printer_address': 'AA:BB'}, bt: FakeTransport(connectFailures: 9));
      expect(await s2.printTest(), contains("Couldn't reach the printer"));
    });
    test('raster-mode receipt prints as GS v 0 (so Urdu names print correctly)', () async {
      final bt = FakeTransport();
      final s = await make({'pos_printer_address': 'AA:BB'}, bt: bt);
      await s.saveProfile(s.receiptProfile!.copyWith(mode: PrintMode.raster));
      final r = ReceiptData(
        businessName: 'چائے خانہ', customer: 'Walk-in', receiptNumber: 'POS-1', dateText: 'today', lines: const [ReceiptLine(name: 'چائے', qtyAndPrice: '1 x 50', total: '50')],
        subtotal: '50', total: '50', payments: const [ReceiptPaymentRow(label: 'Cash', amount: '50')], refunds: const [],
      );
      String? err;
      await TestWidgetsFlutterBinding.instance.runAsync(() async => err = await s.printReceipt(receipt: r));
      expect(err, isNull);
      final w = bt.writes.single;
      expect(w.sublist(0, 2), [0x1B, 0x40]);
      expect(w.contains(0x76), isTrue);
      expect(w.length, greaterThan(2000)); // a real bitmap, not "?" text
    });
  });
}
