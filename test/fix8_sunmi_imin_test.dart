// FIX-8: Sunmi / iMin built-in hardware behind VendorSdk — with FAKE vendor gateways (no device needed).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/data/terminal/built_in_terminal.dart';
import 'package:solvexo_pos/app/data/terminal/imin_adapter.dart';
import 'package:solvexo_pos/app/data/terminal/sunmi_adapter.dart';
import 'package:solvexo_pos/app/data/terminal/vendor_sdk.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';
import 'package:solvexo_pos/app/printing/transport/vendor_sdk_transport.dart';
import 'package:solvexo_pos/app/printing/ui/add_printer_wizard.dart';

class _FakeSunmi implements SunmiGateway {
  bool bindOk = true, throwOnPrint = false;
  String? statusText = 'READY';
  int binds = 0, drawers = 0;
  final printed = <List<int>>[];
  final lcd = <String>[];
  @override
  Future<bool> bind() async {
    binds++;
    return bindOk;
  }

  @override
  Future<void> escPos(List<int> bytes) async {
    if (throwOnPrint) throw Exception('service died');
    printed.add(bytes);
  }

  @override
  Future<void> openDrawer() async => drawers++;
  @override
  Future<String?> status() async => statusText;
  @override
  Future<void> lcdText(String text) async => lcd.add(text);
}

class _FakeImin implements IminGateway {
  bool initOk = true;
  Map<String, dynamic>? st = {'code': '0', 'msg': 'normal'};
  int boxes = 0;
  final printed = <List<int>>[];
  @override
  Future<bool> init() async => initOk;
  @override
  Future<void> escPos(List<int> bytes) async => printed.add(bytes);
  @override
  Future<void> openCashBox() async => boxes++;
  @override
  Future<Map<String, dynamic>?> status() async => st;
}

PrinterProfile _builtIn() => const PrinterProfile(id: 'p', name: 'Built-in', role: PrinterRole.receipt, route: PrinterRoute.vendorSdk, address: 'builtin', language: PrinterLanguage.escpos, mode: PrintMode.native, widthMm: 58, heightMm: 0, dpi: 203);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(BuiltInTerminal.reset);

  group('Sunmi adapter', () {
    test('prints the ESC/POS bytes it is given (raster / Urdu / logo are inside them) and binds once', () async {
      final g = _FakeSunmi();
      final s = SunmiVendorSdk(gateway: g);
      expect(await s.printRaw([0x1B, 0x40, 1, 2, 3]), isTrue);
      expect(await s.printRaw([4]), isTrue);
      expect(g.printed, [[0x1B, 0x40, 1, 2, 3], [4]]);
      expect(g.binds, 1);
    });
    test('no printer service → false; a service that dies mid-print → false and it binds again next time', () async {
      final g = _FakeSunmi()..bindOk = false;
      final s = SunmiVendorSdk(gateway: g);
      expect(await s.printRaw([1]), isFalse);
      g.bindOk = true;
      g.throwOnPrint = true;
      expect(await s.printRaw([1]), isFalse);
      g.throwOnPrint = false;
      expect(await s.printRaw([1]), isTrue);
      expect(g.binds, 3);
    });
    test('cash drawer and paper status', () async {
      final g = _FakeSunmi();
      final s = SunmiVendorSdk(gateway: g);
      expect(await s.openCashDrawer(), isTrue);
      expect(g.drawers, 1);
      expect(await s.printerProblem(), isNull);
      g.statusText = 'OUT_OF_PAPER';
      expect(await s.printerProblem(), contains('out of paper'));
      g.statusText = 'COVER_OPEN';
      expect(await s.printerProblem(), contains('cover'));
    });
  });

  group('iMin adapter', () {
    test('raw print, cash box, paper status', () async {
      final g = _FakeImin();
      final s = IminVendorSdk(gateway: g);
      expect(await s.printRaw([1, 2]), isTrue);
      expect(g.printed, [[1, 2]]);
      expect(await s.openCashDrawer(), isTrue);
      expect(g.boxes, 1);
      expect(await s.printerProblem(), isNull);
      g.st = {'code': '3', 'msg': 'Printer out of paper'};
      expect(await s.printerProblem(), contains('out of paper'));
      expect(await s.showOnCustomerDisplay('Total', 'Rs500.00'), isFalse, reason: 'the customer screen is the till\'s own Presentation display');
    });
    test('init failure → false', () async {
      final s = IminVendorSdk(gateway: _FakeImin()..initOk = false);
      expect(await s.printRaw([1]), isFalse);
      expect(await s.printerProblem(), isNotNull);
    });
  });

  test('detection picks the adapter by the device; an ordinary phone gets none', () {
    final r = VendorSdkRegistry.standard();
    expect(r.forDevice(const DeviceIdentity(manufacturer: 'SUNMI', brand: 'SUNMI', model: 'V2s'))?.vendor, TerminalVendor.sunmi);
    expect(r.forDevice(const DeviceIdentity(manufacturer: 'iMin', brand: 'iMin', model: 'D4-504'))?.vendor, TerminalVendor.imin);
    expect(r.forDevice(const DeviceIdentity(manufacturer: 'samsung', brand: 'samsung', model: 'SM-A546E')), isNull);
  });

  group('route + dispatcher', () {
    test('a phone: the built-in route is hidden and says so; a terminal: it is offered', () async {
      expect(RouteAvailability.usable(PrintPlatform.android).map((e) => e.route), isNot(contains(PrinterRoute.vendorSdk)));
      await BuiltInTerminal.detect(registry: VendorSdkRegistry(adapters: {TerminalVendor.sunmi: () => SunmiVendorSdk(gateway: _FakeSunmi())}), identity: () async => const DeviceIdentity(manufacturer: 'SUNMI', model: 'V2'));
      final i = RouteAvailability.usable(PrintPlatform.android).firstWhere((e) => e.route == PrinterRoute.vendorSdk);
      expect(i.title, 'Built-in printer (Sunmi)');
      expect(RouteAvailability.usable(PrintPlatform.ios).map((e) => e.route), isNot(contains(PrinterRoute.vendorSdk)));
    });
    test('the dispatcher prints through the built-in printer, and a drawer pulse opens the drawer', () async {
      final g = _FakeSunmi();
      BuiltInTerminal.sdk = SunmiVendorSdk(gateway: g);
      final d = PrintDispatcher(platform: PrintPlatform.android, reconnectDelay: Duration.zero);
      expect((await d.send(_builtIn(), [0x1B, 0x40, 65])).ok, isTrue);
      expect(g.printed, hasLength(1));
      expect((await d.send(_builtIn(), const [0x1B, 0x70, 0x00, 0x19, 0xFA])).ok, isTrue);
      expect(g.drawers, 1);
      expect(g.printed, hasLength(1), reason: 'the pulse is not printed');
    });
    test('out of paper / SDK failure → a plain message and the normal fallbacks (system print, share)', () async {
      final g = _FakeSunmi()..statusText = 'OUT_OF_PAPER';
      BuiltInTerminal.sdk = SunmiVendorSdk(gateway: g);
      final d = PrintDispatcher(platform: PrintPlatform.android, reconnectDelay: Duration.zero);
      var r = await d.send(_builtIn(), [1]);
      expect(r.ok, isFalse);
      expect(r.error, contains('out of paper'));
      expect(r.fallbacks, contains(PrintFallback.systemPrint));
      g.statusText = 'READY';
      g.throwOnPrint = true;
      r = await d.send(_builtIn(), [1]);
      expect(r.ok, isFalse);
      expect(r.fallbacks, contains(PrintFallback.share));
    });
    test('the transport lists exactly one printer on a terminal and none on a phone', () async {
      expect(await VendorSdkTransport(sdk: () => null).discover(), isEmpty);
      BuiltInTerminal.sdk = SunmiVendorSdk(gateway: _FakeSunmi());
      expect((await VendorSdkTransport().discover()).single.address, 'builtin');
    });
  });

  testWidgets('wizard on a Sunmi terminal: Built-in printer is a connection type; no search step; saved as a vendor-route profile', (t) async {
    Get.reset();
    SharedPreferences.setMockInitialValues({});
    BuiltInTerminal.sdk = SunmiVendorSdk(gateway: _FakeSunmi());
    final svc = ThermalPrinterService(reconnectDelay: Duration.zero, platform: PrintPlatform.android);
    await svc.init();
    await t.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(ResponsiveSizer(builder: (_, _, _) => GetMaterialApp(home: Scaffold(body: AddPrinterWizard(service: svc)))));
    await t.pump();
    await t.tap(find.byKey(const Key('role-receipt')));
    await t.pump();
    expect(find.byKey(const Key('route-vendorSdk')), findsOneWidget);
    expect(find.text('Built-in printer (Sunmi)'), findsWidgets);
    await t.tap(find.byKey(const Key('route-vendorSdk')));
    await t.pump();
    expect(find.text('What kind of printer is it?'), findsOneWidget, reason: 'straight to the printer type: nothing to search for');
  });
}
