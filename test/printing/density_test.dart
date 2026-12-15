// Darkness / speed of label printers: each language counts darkness on its own scale (TSPL DENSITY 0–15, ZPL ~SD 0–30, CPCL TONE 0–200), the
// value reaches the bytes, the preset's default is the starting point, and the wizard / printer settings let the owner change it and
// print a test label right away. Fake transports only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/printing/drivers/print_driver.dart';
import 'package:solvexo_pos/app/printing/models/label_density.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_preset.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';
import 'package:solvexo_pos/app/printing/ui/add_printer_wizard.dart';
import 'package:solvexo_pos/app/printing/ui/printers_sheet.dart';

import 'framework_test.dart' show FakeTransport;
import 'golden_bytes.dart';

PrinterProfile _p(PrinterLanguage l, {int? darkness, int speed = 4}) => PrinterProfile(id: 'l', name: 'L', role: PrinterRole.label, language: l, widthMm: 50, heightMm: 30, darkness: darkness, speed: speed);
const _job = LabelJob(widthMm: 50, heightMm: 30, elements: [LabelText(8, 8, 'Tea'), LabelBarcode(8, 40, '2000000000015', type: LabelBarcodeType.ean13)]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('scales and defaults per language', () {
    test('ranges: TSPL 0–15, ZPL 0–30, CPCL 0–200; ESC/POS has none', () {
      expect((LabelDensity.tspl.min, LabelDensity.tspl.max), (0, 15));
      expect((LabelDensity.zpl.min, LabelDensity.zpl.max), (0, 30));
      expect((LabelDensity.cpcl.min, LabelDensity.cpcl.max), (0, 200));
      expect(LabelDensity.of(PrinterLanguage.escpos), isNull);
      expect(LabelDensity.tspl.supportsSpeed && LabelDensity.zpl.supportsSpeed, isTrue);
      expect(LabelDensity.cpcl.supportsSpeed, isFalse); // the CPCL driver sends no speed
    });
    test('a new profile starts at its language\'s default; a stored value is clamped to its language\'s range', () {
      expect(_p(PrinterLanguage.tspl).darkness, 8);
      expect(_p(PrinterLanguage.zpl).darkness, 15);
      expect(_p(PrinterLanguage.cpcl).darkness, 0);
      expect(PrinterProfile.fromJson({'id': 'x', 'language': 'tspl', 'darkness': 99})!.darkness, 15);
      expect(PrinterProfile.fromJson({'id': 'x', 'language': 'zpl', 'darkness': 99})!.darkness, 30);
      expect(PrinterProfile.fromJson({'id': 'x', 'language': 'cpcl', 'darkness': 999})!.darkness, 200);
      expect(PrinterProfile.fromJson({'id': 'x', 'language': 'zpl'})!.darkness, 15); // missing → default
    });
    test('changing the language goes back to that language\'s default (unless a value is given)', () {
      expect(_p(PrinterLanguage.tspl, darkness: 12).copyWith(language: PrinterLanguage.zpl).darkness, 15);
      expect(_p(PrinterLanguage.tspl, darkness: 12).copyWith(darkness: 12).darkness, 12);
      expect(_p(PrinterLanguage.tspl, darkness: 12).copyWith(speed: 2).darkness, 12);
    });
    test('presets carry their own default into the new profile', () {
      const pr = PrinterPreset(id: 't', name: 'T', role: PrinterRole.label, language: PrinterLanguage.tspl, widthMm: 50, darkness: 11, speed: 3);
      final p = pr.toProfile(id: 'x', name: 'x');
      expect((p.darkness, p.speed), (11, 3));
      expect(PrinterPresets.byId('pospro_label')!.toProfile(id: 'x', name: 'x').darkness, 8);
      expect(PrinterPresets.byId('zebra')!.toProfile(id: 'x', name: 'x').darkness, 15);
    });
  });

  group('the value reaches the bytes in the language\'s own command', () {
    test('TSPL DENSITY and SPEED', () {
      final b = dumpBytes(const TsplDriver().nativeLabel(_job, _p(PrinterLanguage.tspl, darkness: 13, speed: 2)));
      expect(b, contains('DENSITY 13'));
      expect(b, contains('SPEED 2'));
      expect(dumpBytes(const TsplDriver().nativeLabel(_job, _p(PrinterLanguage.tspl, darkness: 0))), contains('DENSITY 0'));
    });
    test('ZPL ~SD (two digits, 0–30) and ^PR', () {
      expect(dumpBytes(const ZplDriver().nativeLabel(_job, _p(PrinterLanguage.zpl, darkness: 7))), startsWith('~SD07^XA'));
      final b = dumpBytes(const ZplDriver().nativeLabel(_job, _p(PrinterLanguage.zpl, darkness: 30, speed: 3)));
      expect(b, startsWith('~SD30^XA'));
      expect(b, contains('^PR4'));
      expect(b, isNot(contains('^MD')));
    });
    test('CPCL TONE only when it differs from the printer\'s own setting (0)', () {
      expect(dumpBytes(const CpclDriver().nativeLabel(_job, _p(PrinterLanguage.cpcl))), isNot(contains('TONE')));
      expect(dumpBytes(const CpclDriver().nativeLabel(_job, _p(PrinterLanguage.cpcl, darkness: 100))), contains('TONE 100'));
    });
  });

  group('wizard and printer settings', () {
    late FakeTransport net;

    Future<ThermalPrinterService> pump(WidgetTester t, {List<PrinterProfile> profiles = const [], Widget Function(ThermalPrinterService)? home}) async {
      Get.reset();
      SharedPreferences.setMockInitialValues({});
      net = FakeTransport();
      final svc = ThermalPrinterService(transport: FakeTransport(), networkTransport: net, reconnectDelay: Duration.zero, platform: PrintPlatform.android);
      await svc.init();
      svc.profiles.assignAll(profiles);
      await t.binding.setSurfaceSize(const Size(500, 1600));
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

    Future<void> toTestStep(WidgetTester t, String preset) async {
      await tapKey(t, 'role-label');
      await tapKey(t, 'route-network');
      await t.enterText(find.byKey(const Key('netHost')), '192.168.1.60');
      await tapKey(t, 'netNext');
      await tapKey(t, 'preset-$preset');
    }

    testWidgets('the wizard shows darkness + speed for a label printer, starts at the preset default, and the test label carries the chosen value', (t) async {
      final svc = await pump(t);
      await toTestStep(t, 'pospro_label');
      expect(find.byKey(const Key('darknessSlider')), findsOneWidget);
      expect(find.text('8'), findsWidgets);
      expect(find.byKey(const Key('darknessNote')), findsOneWidget);
      expect(find.textContaining('TSPL DENSITY 0–15'), findsOneWidget);
      await tapKey(t, 'speed_2');
      final slider = find.byKey(const Key('darknessSlider'));
      await t.ensureVisible(slider);
      await t.drag(slider, const Offset(400, 0)); // all the way to the right
      await t.pump();
      expect(t.widget<Text>(find.byKey(const Key('darknessValue'))).data, '15');
      await tapAsync(t, 'wizardTest');
      final sent = dumpBytes(net.writes.single);
      expect(sent, contains('DENSITY 15'));
      expect(sent, contains('SPEED 2'));
      await tapKey(t, 'darknessReset'); // back to the preset's default
      expect(t.widget<Text>(find.byKey(const Key('darknessValue'))).data, '8');
      await tapAsync(t, 'wizardSave');
      expect((svc.profiles.single.darkness, svc.profiles.single.speed), (8, 4));
    });

    testWidgets('switching the language switches the scale (ZPL 0–30, CPCL without speed); a receipt printer has no darkness control', (t) async {
      await pump(t);
      await toTestStep(t, 'zebra');
      expect(find.textContaining('ZPL ~SD 0–30'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const Key('darknessValue'))).data, '15');
      await tapKey(t, 'lang-CPCL');
      expect(find.textContaining('CPCL TONE 0–200'), findsOneWidget);
      expect(find.byKey(const Key('speed_1')), findsNothing);
      expect(t.widget<Text>(find.byKey(const Key('darknessValue'))).data, '0');
      await tapKey(t, 'lang-TSPL');
      expect(t.widget<Text>(find.byKey(const Key('darknessValue'))).data, '8');
      Get.reset();
      await pump(t);
      await tapKey(t, 'role-receipt');
      await tapKey(t, 'route-network');
      await t.enterText(find.byKey(const Key('netHost')), '192.168.1.61');
      await tapKey(t, 'netNext');
      await tapKey(t, 'preset-generic_escpos_80');
      expect(find.byKey(const Key('darknessSlider')), findsNothing);
    });

    testWidgets('printer settings: change darkness, print the test label with it, save; a receipt printer has no settings button', (t) async {
      const label = PrinterProfile(id: 'l1', name: 'POSPRO', role: PrinterRole.label, route: PrinterRoute.network, address: '10.0.0.5:9100', language: PrinterLanguage.tspl, widthMm: 50, heightMm: 30, mode: PrintMode.raster, presetId: 'pospro_label');
      const receipt = PrinterProfile(id: 'r1', name: 'Counter', role: PrinterRole.receipt, route: PrinterRoute.network, address: '10.0.0.6:9100', language: PrinterLanguage.escpos);
      final svc = await pump(t, profiles: [label, receipt], home: (s) => PrintersSheet(service: s));
      expect(find.byKey(const Key('settings-r1')), findsNothing);
      await tapKey(t, 'settings-l1');
      await t.pump(const Duration(milliseconds: 400));
      await t.drag(find.byKey(const Key('darknessSlider')), const Offset(-400, 0)); // to 0
      await t.pump();
      expect(t.widget<Text>(find.byKey(const Key('darknessValue'))).data, '0');
      await tapAsync(t, 'settingsTest');
      expect(dumpBytes(net.writes.single), contains('DENSITY 0'));
      expect(find.byKey(const Key('settingsMessage')), findsOneWidget);
      await tapAsync(t, 'settingsSave');
      await t.pump(const Duration(milliseconds: 400));
      expect(svc.profiles.firstWhere((e) => e.id == 'l1').darkness, 0);
      expect(svc.profiles.firstWhere((e) => e.id == 'l1').presetId, 'pospro_label'); // nothing else about the printer changed
    });
  });
}
