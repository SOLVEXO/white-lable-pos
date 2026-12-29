// The shared label size picker: unit conversion, validation, saved custom sizes (device + server sync), the same picker in the four places
// (wizard, printer settings, template editor, Print labels sheet) and the layout scaling for 2" x 1" and a custom size.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/printing/labels/label_layout.dart';
import 'package:solvexo_pos/app/printing/labels/label_size.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/labels/label_template_store.dart';
import 'package:solvexo_pos/app/printing/labels/label_templates_controller.dart';
import 'package:solvexo_pos/app/printing/labels/print_labels_controller.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/pdf_fallback.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';
import 'package:solvexo_pos/app/printing/ui/add_printer_wizard.dart';
import 'package:solvexo_pos/app/printing/ui/label_size_picker.dart';
import 'package:solvexo_pos/app/printing/ui/label_templates_view.dart';
import 'package:solvexo_pos/app/printing/ui/print_labels_sheet.dart';
import 'package:solvexo_pos/app/printing/ui/printers_sheet.dart';
import 'package:solvexo_pos/core/design/design.dart';

import '../support/sale_harness.dart';
import 'framework_test.dart' show FakeTransport;
import 'golden_bytes.dart';

PrinterProfile _label({double w = 50, double h = 30}) => PrinterProfile(
    id: 'l1', name: 'POSPRO', role: PrinterRole.label, route: PrinterRoute.network, address: '10.0.0.5:9100', language: PrinterLanguage.tspl, widthMm: w, heightMm: h, headWidthMm: 108);

void main() {
  SaleHarness.setUpAllShared();
  late MockPosRepository repo;
  final serverSizesByStore = <String, List<LabelSize>>{};
  late List<({List<Map<String, dynamic>> templates, List<Map<String, dynamic>>? sizes})> puts;
  var putOk = true;

  setUp(() {
    SharedPreferences.setMockInitialValues({'store_id': 'st1'});
    repo = MockPosRepository();
    serverSizesByStore.clear();
    puts = [];
    putOk = true;
    when(() => repo.getLabelTemplates(any())).thenAnswer((_) async => null);
    when(() => repo.getLabelSizes(any())).thenAnswer((inv) async => serverSizesByStore[inv.positionalArguments[0]] ?? []);
    when(() => repo.putLabelTemplates(any(), any(), sizes: any(named: 'sizes'))).thenAnswer((inv) async {
      puts.add((templates: inv.positionalArguments[1] as List<Map<String, dynamic>>, sizes: inv.namedArguments[#sizes] as List<Map<String, dynamic>>?));
      final sent = inv.namedArguments[#sizes] as List<Map<String, dynamic>>?;
      if (putOk && sent != null) serverSizesByStore[inv.positionalArguments[0] as String] = [for (final x in sent) LabelSize.fromJson(x)!]; // the fake server keeps what it was sent
      return (success: putOk, message: putOk ? null : 'offline');
    });
    ServerCapabilities.releaseTwo.value = null;
    ServerCapabilities.features.clear();
  });
  tearDown(() {
    ServerCapabilities.releaseTwo.value = null;
    ServerCapabilities.features.clear();
    Get.reset();
  });

  LabelSizeLibrary lib({String store = 'st1'}) => LabelSizeLibrary(store: LabelTemplateStore(repository: repo), storeId: store);

  group('unit conversion', () {
    test('inches convert exactly to mm (1 in = 25.4 mm), kept to 0.1 mm', () {
      expect(LabelSizes.toMm(1, LengthUnit.inch), 25.4);
      expect(LabelSizes.toMm(2, LengthUnit.inch), 50.8);
      expect(LabelSizes.toMm(4, LengthUnit.inch), 101.6);
      expect(LabelSizes.toMm(6, LengthUnit.inch), 152.4);
      expect(LabelSizes.toMm(1.5, LengthUnit.inch), 38.1);
      expect(LabelSizes.toMm(50.84, LengthUnit.mm), 50.8);
      expect(LabelSizes.toMm(50.86, LengthUnit.mm), 50.9);
    });
    test('mm → the unit shown: no trailing zeros', () {
      expect(LabelSizes.format(50.8, LengthUnit.mm), '50.8');
      expect(LabelSizes.format(50, LengthUnit.mm), '50');
      expect(LabelSizes.format(50.8, LengthUnit.inch), '2');
      expect(LabelSizes.format(25.4, LengthUnit.inch), '1');
      expect(LabelSizes.format(38.1, LengthUnit.inch), '1.5');
      expect(LabelSizes.fromMm(25.4, LengthUnit.inch), closeTo(1, 1e-9));
    });
    test('the presets are the shared list: the four brief sizes, 2×1 in, 4×2 in and 4×6 in', () {
      expect([for (final s in LabelSizes.presets) (s.widthMm, s.heightMm)], [(40.0, 30.0), (50.0, 30.0), (38.0, 25.0), (50.0, 25.0), (50.8, 25.4), (101.6, 50.8), (101.6, 152.4)]);
      expect(LabelSizes.match(50.8, 25.4, 2, const [])!.name, '2 × 1 in');
      expect(LabelSizes.match(50.8, 25.4, 3, const []), isNull); // another gap = another (unsaved) size
    });
  });

  group('validation (the reason is in words)', () {
    String? v(double? w, double? h, double? g, {double max = 108, LengthUnit u = LengthUnit.mm}) => LabelSizes.validate(widthMm: w, heightMm: h, gapMm: g, maxWidthMm: max, unit: u);
    test('a valid size passes, including the edges', () {
      expect(v(50.8, 25.4, 2), isNull);
      expect(v(10, 10, 0), isNull);
      expect(v(108, 300, 10), isNull);
    });
    test('width: 10 mm up to the printer head', () {
      expect(v(9.9, 25, 2), contains('Width must be 10–108 mm'));
      expect(v(108.1, 25, 2), allOf(contains('10–108 mm'), contains('print head')));
      expect(v(80.1, 25, 2, max: 80), contains('10–80 mm')); // another printer, another head
      expect(v(null, 25, 2), 'Enter the label width.');
    });
    test('height 10–300 mm, gap 0–10 mm', () {
      expect(v(50, 9.9, 2), contains('Height must be 10–300 mm'));
      expect(v(50, 300.1, 2), contains('10–300 mm'));
      expect(v(50, null, 2), 'Enter the label height.');
      expect(v(50, 25, 10.1), contains('Gap must be 0–10 mm'));
      expect(v(50, 25, -0.1), contains('0–10 mm'));
      expect(v(50, 25, null), contains('gap'));
    });
    test('the reason is written in the unit the owner types in', () {
      expect(v(120 / 25.4 * 25.4, 25, 2, u: LengthUnit.inch), contains('in'));
      expect(v(120, 25, 2, u: LengthUnit.inch), contains('0.394–4.252 in'));
    });
  });

  group('LabelSize', () {
    test('JSON round trip, and a record without a name or numbers is dropped', () {
      const s = LabelSize(id: 's1', name: 'Shop sticker 2x1', widthMm: 50.8, heightMm: 25.4, gapMm: 2);
      final b = LabelSize.fromJson(s.toJson())!;
      expect((b.id, b.name, b.widthMm, b.heightMm, b.gapMm), ('s1', 'Shop sticker 2x1', 50.8, 25.4, 2.0));
      expect(LabelSize.fromJson({'id': 's', 'name': ' ', 'widthMm': 1, 'heightMm': 1}), isNull);
      expect(LabelSize.fromJson({'id': 's', 'name': 'x', 'widthMm': 'a', 'heightMm': 1}), isNull);
      expect(LabelSize.fromJson('nope'), isNull);
    });
  });

  group('saved custom sizes (library)', () {
    test('save, edit and delete; they survive a restart and belong to ONE store', () async {
      final a = lib();
      await a.load();
      expect(a.saved, isEmpty);
      expect(await a.save(name: 'Shop sticker 2x1', widthMm: 50.8, heightMm: 25.4, gapMm: 2), isNull);
      expect(await a.save(name: 'Parcel', widthMm: 100, heightMm: 150, gapMm: 3), isNull);
      final id = a.saved.first.id;
      expect(await a.save(id: id, name: 'Shop sticker 2 x 1 in', widthMm: 50.8, heightMm: 25.4, gapMm: 2.5), isNull); // edit
      final again = lib();
      await again.load();
      expect(again.saved.map((s) => (s.name, s.gapMm)), [('Shop sticker 2 x 1 in', 2.5), ('Parcel', 3.0)]);
      final other = lib(store: 'st2');
      await other.load();
      expect(other.saved, isEmpty);
      await again.delete(id);
      final third = lib();
      await third.load();
      expect(third.saved.map((s) => s.name), ['Parcel']);
    });
    test('name rules: needed, at most 40 characters, unique (any letter case) — nothing saved on a refusal', () async {
      final a = lib();
      await a.load();
      expect(await a.save(name: '  ', widthMm: 50, heightMm: 30, gapMm: 2), 'Give the size a name.');
      expect(await a.save(name: 'x' * 41, widthMm: 50, heightMm: 30, gapMm: 2), contains('40'));
      await a.save(name: 'Shelf', widthMm: 50, heightMm: 30, gapMm: 2);
      expect(await a.save(name: 'SHELF', widthMm: 40, heightMm: 30, gapMm: 2), contains('already called'));
      expect(await a.save(id: a.saved.single.id, name: 'shelf', widthMm: 40, heightMm: 30, gapMm: 2), isNull); // renaming itself is fine
      expect(a.saved.single.widthMm, 40);
    });
    test('synced with the templates when the server has labelSizes: the PUT carries the list; a refresh takes the server list', () async {
      ServerCapabilities.releaseTwo.value = true;
      ServerCapabilities.features.addAll({'labelTemplates', 'labelSizes'});
      final a = lib();
      await a.load();
      await a.save(name: 'Shop sticker 2x1', widthMm: 50.8, heightMm: 25.4, gapMm: 2);
      expect(puts, hasLength(1));
      expect(puts.single.sizes!.single, containsPair('name', 'Shop sticker 2x1'));
      expect(puts.single.sizes!.single, containsPair('widthMm', 50.8));
      expect(a.notice, isNull);
      serverSizesByStore['st1'] = [const LabelSize(id: 'srv', name: 'From another till', widthMm: 60, heightMm: 40)];
      final b = lib();
      await b.load();
      expect(b.saved.single.name, 'From another till');
    });
    test('on the device only when offline or with an older server — and the owner is told', () async {
      ServerCapabilities.releaseTwo.value = true;
      ServerCapabilities.features.addAll({'labelTemplates'}); // no labelSizes: an older server
      final a = lib();
      await a.load();
      await a.save(name: 'Mine', widthMm: 50.8, heightMm: 25.4, gapMm: 2);
      expect(puts, isEmpty);
      expect(a.notice, contains('this device only'));
      expect(lib().saved.length, 0); // (not loaded yet) …
      final again = lib();
      await again.load();
      expect(again.saved.single.name, 'Mine'); // … but the device keeps it
      ServerCapabilities.features.add('labelSizes');
      putOk = false;
      await again.save(name: 'Second', widthMm: 40, heightMm: 30, gapMm: 2);
      expect(puts, hasLength(1));
      expect(again.notice, contains('offline'));
      expect(again.saved.map((s) => s.name), ['Mine', 'Second']);
    });
    test('an older server gets whole-mm templates inside its old limits (the device keeps the exact size)', () async {
      ServerCapabilities.releaseTwo.value = true;
      ServerCapabilities.features.addAll({'labelTemplates'});
      final store = LabelTemplateStore(repository: repo);
      when(() => repo.putLabelTemplates(any(), any())).thenAnswer((inv) async {
        puts.add((templates: inv.positionalArguments[1] as List<Map<String, dynamic>>, sizes: null));
        return (success: true, message: null);
      });
      final r = await store.save('st1', [const LabelTemplate(id: 't', name: '2x1', widthMm: 50.8, heightMm: 25.4, isDefault: true)]);
      expect(r.error, isNull);
      expect(puts.single.templates.single, allOf(containsPair('widthMm', 51), containsPair('heightMm', 25)));
      expect((await store.load()).single.widthMm, 50.8);
    });
  });

  group('the picker', () {
    late LabelSize? got;
    var calls = 0;
    Future<void> pumpPicker(WidgetTester t, {double w = 50, double h = 30, double gap = 2, double max = 108, LabelSizeLibrary? library, String? Function(double, double)? fit}) async {
      got = null;
      calls = 0;
      await t.binding.setSurfaceSize(const Size(500, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(theme: AppTheme.light, home: Scaffold(body: SingleChildScrollView(child: StatefulBuilder(builder: (c, set) {
            return LabelSizePicker(widthMm: w, heightMm: h, gapMm: gap, maxWidthMm: max, library: library ?? lib(), fitProblem: fit, onChanged: (s) {
              got = s;
              calls++;
              set(() {
                w = s.widthMm;
                h = s.heightMm;
                gap = s.gapMm;
              });
            });
          }))))));
      for (var i = 0; i < 4; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await t.pump();
      }
    }

    Future<void> tapKey(WidgetTester t, String k) async {
      await t.ensureVisible(find.byKey(Key(k)));
      await t.tap(find.byKey(Key(k)));
      await t.pump();
    }

    Future<void> type(WidgetTester t, String k, String v) async {
      await t.ensureVisible(find.byKey(Key(k)));
      await t.enterText(find.byKey(Key(k)), v);
      await t.pump();
    }

    testWidgets('offers every preset; choosing one applies size AND gap, and the summary + outline follow', (t) async {
      await pumpPicker(t);
      for (final s in LabelSizes.presets) {
        expect(find.byKey(Key('size_${s.id}')), findsOneWidget);
      }
      expect(find.byKey(const Key('size_custom')), findsOneWidget);
      await tapKey(t, 'size_p4x6in');
      expect((got!.widthMm, got!.heightMm, got!.gapMm), (101.6, 152.4, 3.0));
      expect(t.widget<Text>(find.byKey(const Key('sizeSummary'))).data, '101.6 × 152.4 mm · gap 3 mm');
      expect(find.byKey(const Key('sizePreview')), findsOneWidget);
      await tapKey(t, 'size_p2x1in');
      expect((got!.widthMm, got!.heightMm), (50.8, 25.4));
    });

    testWidgets('Custom size…: typing in inches converts exactly (2 × 1 in → 50.8 × 25.4 mm) and applies at once', (t) async {
      await pumpPicker(t);
      await tapKey(t, 'size_custom');
      await tapKey(t, 'unit_inch');
      await type(t, 'sizeWidth', '2');
      await type(t, 'sizeHeight', '1');
      expect((got!.widthMm, got!.heightMm), (50.8, 25.4));
      expect(find.byKey(const Key('sizeError')), findsNothing);
      await tapKey(t, 'unit_mm'); // back to mm: the fields now show the exact mm
      expect(t.widget<TextField>(find.byKey(const Key('sizeWidth'))).controller!.text, '50.8');
      expect(t.widget<TextField>(find.byKey(const Key('sizeHeight'))).controller!.text, '25.4');
      await type(t, 'sizeGap', '2,5'); // a decimal comma is fine
      expect(got!.gapMm, 2.5);
    });

    testWidgets('invalid input shows the reason and changes nothing', (t) async {
      await pumpPicker(t);
      await tapKey(t, 'size_custom');
      await type(t, 'sizeWidth', '60');
      final before = calls;
      await type(t, 'sizeWidth', '120');
      expect(t.widget<Text>(find.byKey(const Key('sizeError'))).data, allOf(contains('10–108 mm'), contains('print head')));
      expect(calls, before); // nothing applied
      await type(t, 'sizeWidth', '60');
      await type(t, 'sizeHeight', '5');
      expect(t.widget<Text>(find.byKey(const Key('sizeError'))).data, contains('Height must be 10–300 mm'));
      await type(t, 'sizeHeight', '40');
      await type(t, 'sizeGap', '11');
      expect(t.widget<Text>(find.byKey(const Key('sizeError'))).data, contains('Gap must be 0–10 mm'));
      await type(t, 'sizeGap', '');
      expect(t.widget<Text>(find.byKey(const Key('sizeError'))).data, contains('gap'));
      expect(t.widget<FilledButton>(find.byKey(const Key('sizeSave'))).onPressed, isNull); // nothing to save while it is invalid
    });

    testWidgets('the width limit is the printer head of THIS printer', (t) async {
      await pumpPicker(t, max: 80);
      await tapKey(t, 'size_custom');
      await type(t, 'sizeWidth', '85');
      expect(t.widget<Text>(find.byKey(const Key('sizeError'))).data, contains('10–80 mm'));
      await type(t, 'sizeWidth', '80');
      expect(find.byKey(const Key('sizeError')), findsNothing);
      expect(got!.widthMm, 80);
    });

    testWidgets('save a custom size with a name: it appears in the list, can be chosen, edited and deleted', (t) async {
      final l = lib();
      await pumpPicker(t, library: l);
      await tapKey(t, 'size_custom');
      await tapKey(t, 'unit_inch');
      await type(t, 'sizeWidth', '2');
      await type(t, 'sizeHeight', '1');
      await type(t, 'sizeGap', '0.1'); // 0.1 in = 2.5 mm (2 × 1 in with a 2 mm gap would be the built-in preset)
      expect(t.widget<FilledButton>(find.byKey(const Key('sizeSave'))).onPressed, isNull); // a name is needed
      await type(t, 'sizeName', 'Shop sticker 2x1');
      await tapKey(t, 'sizeSave');
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await t.pump();
      expect(l.saved.single.name, 'Shop sticker 2x1');
      expect((l.saved.single.widthMm, l.saved.single.heightMm), (50.8, 25.4));
      final id = l.saved.single.id;
      expect(find.byKey(Key('size_$id')), findsOneWidget);
      expect(find.text('Shop sticker 2x1'), findsWidgets);
      await tapKey(t, 'size_p4x2in');
      await tapKey(t, 'size_$id');
      expect((got!.id, got!.widthMm), (id, 50.8));
      // edit
      await tapKey(t, 'sizeEdit');
      await tapKey(t, 'unit_mm');
      await type(t, 'sizeName', 'Shop sticker');
      await type(t, 'sizeGap', '3.5');
      await tapKey(t, 'sizeSave');
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await t.pump();
      expect((l.saved.single.name, l.saved.single.gapMm), ('Shop sticker', 3.5));
      expect(find.text('Shop sticker'), findsWidgets);
      // delete
      await tapKey(t, 'size_$id');
      await tapKey(t, 'sizeDelete');
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await t.pump();
      expect(l.saved, isEmpty);
      expect(find.byKey(Key('size_$id')), findsNothing);
    });

    testWidgets('a duplicate name is refused with the reason; presets cannot be edited or deleted', (t) async {
      final l = lib();
      await l.load();
      await l.save(name: 'Shelf', widthMm: 40, heightMm: 30, gapMm: 2);
      await pumpPicker(t, library: l);
      await tapKey(t, 'size_custom');
      await type(t, 'sizeWidth', '60');
      await type(t, 'sizeName', 'shelf');
      await tapKey(t, 'sizeSave');
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await t.pump();
      expect(t.widget<Text>(find.byKey(const Key('sizeSaveError'))).data, contains('already called'));
      expect(l.saved, hasLength(1));
      await tapKey(t, 'size_p50x30');
      expect(find.byKey(const Key('sizeEdit')), findsNothing);
      expect(find.byKey(const Key('sizeDelete')), findsNothing);
    });

    testWidgets('a size the content cannot fit shows the warning', (t) async {
      await pumpPicker(t, fit: (w, h) => w < 20 ? 'Too narrow: test' : null);
      expect(find.byKey(const Key('sizeFitWarning')), findsNothing);
      await tapKey(t, 'size_custom');
      await type(t, 'sizeWidth', '15');
      expect(find.text('Too narrow: test'), findsOneWidget);
    });
  });

  group('the same picker in all four places', () {
    Future<void> pumpApp(WidgetTester t, Widget home) async {
      await t.binding.setSurfaceSize(const Size(500, 2000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(theme: AppTheme.light, home: home)));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> tapKey(WidgetTester t, String k) async {
      await t.ensureVisible(find.byKey(Key(k)));
      await t.tap(find.byKey(Key(k)));
      await t.pump();
    }

    ThermalPrinterService printerService(FakeTransport net, {List<PrinterProfile> profiles = const []}) {
      final s = ThermalPrinterService(transport: FakeTransport(), networkTransport: net, reconnectDelay: Duration.zero, platform: PrintPlatform.android);
      s.profiles.assignAll(profiles);
      return s;
    }

    testWidgets('template editor: choosing 2 × 1 in sets the template to 50.8 × 25.4 and the preview is redrawn; the layout is checked for fit', (t) async {
      final c = LabelTemplatesController(store: LabelTemplateStore(repository: repo), storeId: 'st1')..onInit();
      await pumpApp(t, LabelTemplatesView(controller: c, sizeLibrary: lib()));
      expect(find.byKey(const Key('tplSizePicker')), findsOneWidget);
      await tapKey(t, 'size_p2x1in');
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect((c.current.widthMm, c.current.heightMm), (50.8, 25.4));
      expect(find.byKey(const Key('labelPreview')), findsOneWidget);
      await tapKey(t, 'size_custom');
      await t.enterText(find.byKey(const Key('sizeWidth')), '12');
      await t.pump();
      expect(find.byKey(const Key('sizeFitWarning')), findsOneWidget); // a 12 mm label cannot carry a scannable EAN-13
      expect(c.current.widthMm, 12);
      await t.enterText(find.byKey(const Key('sizeWidth')), '120'); // over the template limit (110): refused, template unchanged
      await t.pump();
      expect(find.byKey(const Key('sizeError')), findsOneWidget);
      expect(c.current.widthMm, 12);
    });

    testWidgets('add-printer wizard: the POSPRO preset starts at 2 × 1 in; picking 4 × 2 in goes into the printer profile and the TSPL SIZE', (t) async {
      final net = FakeTransport();
      final svc = printerService(net);
      await svc.init();
      await pumpApp(t, Scaffold(body: AddPrinterWizard(service: svc, sizeLibrary: lib())));
      await tapKey(t, 'role-label');
      await tapKey(t, 'route-network');
      await t.enterText(find.byKey(const Key('netHost')), '192.168.1.60');
      await tapKey(t, 'netNext');
      await tapKey(t, 'preset-pospro_label');
      expect(find.byKey(const Key('wizardSizePicker')), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const Key('sizeSummary'))).data, '50.8 × 25.4 mm · gap 2 mm');
      await tapKey(t, 'size_p4x2in');
      await t.runAsync(() async {
        await t.ensureVisible(find.byKey(const Key('wizardTest')));
        await t.tap(find.byKey(const Key('wizardTest')));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await t.pump();
      expect(dumpBytes(net.writes.single), allOf(contains('SIZE 107.9 mm,50.8 mm'), contains('GAP 2 mm,0 mm'))); // 101.6 mm + the preset's −3.5 mm shift, limited to the 108 mm head (±3.2 mm)
    });

    testWidgets('printer settings: the size is changed here, validated against THIS printer head, and saved into the profile', (t) async {
      final net = FakeTransport();
      final svc = printerService(net, profiles: [_label().copyWith(headWidthMm: 80)]);
      await svc.init();
      svc.profiles.assignAll([_label().copyWith(headWidthMm: 80)]);
      await pumpApp(t, Scaffold(body: PrinterSettingsSheet(service: svc, profile: svc.profiles.single, sizeLibrary: lib())));
      expect(find.byKey(const Key('settingsSizePicker')), findsOneWidget);
      await tapKey(t, 'size_custom');
      await t.enterText(find.byKey(const Key('sizeWidth')), '90');
      await t.pump();
      expect(t.widget<Text>(find.byKey(const Key('sizeError'))).data, contains('10–80 mm'));
      await t.enterText(find.byKey(const Key('sizeWidth')), '70.5');
      await t.enterText(find.byKey(const Key('sizeHeight')), '45');
      await t.enterText(find.byKey(const Key('sizeGap')), '3');
      await t.pump();
      await tapKey(t, 'settingsSave');
      await t.pump(const Duration(milliseconds: 100));
      final p = svc.profiles.single;
      expect((p.widthMm, p.heightMm, p.gapMm), (70.5, 45.0, 3.0));
    });

    testWidgets('Print labels sheet: the same picker, this run only; the preview follows and the TSPL SIZE carries it', (t) async {
      final net = FakeTransport();
      final svc = printerService(net, profiles: [_label()]);
      final out = PdfFallbackOutput(systemPrint: (pdf, name) async => true, share: (pdf, name) async {});
      final c = PrintLabelsController(
        items: const [LabelItem(name: 'Tea', variant: 'Large', priceMinor: 1250, barcode: '2000000000015', sku: 'TEA-L', qty: 1, variantId: 'v1')],
        printer: svc, output: out, storeId: 'st1', storeName: 'Corner Cafe', currency: 'PKR', exponent: 2, templateStore: LabelTemplateStore(repository: repo), repository: repo, isManager: true, online: () => true,
      )..onInit();
      await pumpApp(t, Scaffold(body: SingleChildScrollView(child: PrintLabelsBody(controller: c, sizeLibrary: lib()))));
      expect(find.byKey(const Key('printSizePicker')), findsOneWidget);
      await tapKey(t, 'size_p2x1in');
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pump();
      expect((c.profile.value!.widthMm, c.profile.value!.heightMm), (50.8, 25.4));
      expect(svc.profiles.single.widthMm, 50.0, reason: 'the saved printer profile is not touched by a one-off size');
      expect(c.preview.value, isNotNull);
      expect((c.preview.value!.width, c.preview.value!.height), (408, 203)); // 50.8 × 25.4 mm at 203 dpi (width padded to a multiple of 8)
      await t.runAsync(() async {
        await tapKey(t, 'labelPrint');
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await t.pump();
      expect(net.writes, isNotEmpty);
      expect(dumpBytes(net.writes.first), contains('SIZE 50.8 mm,25.4 mm'));
    });
    testWidgets('Print labels sheet: the template list and the preview always show the size that will print (printer profile size, live)', (t) async {
      final net = FakeTransport();
      final svc = printerService(net, profiles: [_label().copyWith(widthMm: 50.8, heightMm: 25.4)]);
      final out = PdfFallbackOutput(systemPrint: (pdf, name) async => true, share: (pdf, name) async {});
      final c = PrintLabelsController(
        items: const [LabelItem(name: 'Tea', variant: 'Large', priceMinor: 1250, barcode: '2000000000015', sku: 'TEA-L', qty: 1, variantId: 'v1')],
        printer: svc, output: out, storeId: 'st1', storeName: 'Corner Cafe', currency: 'PKR', exponent: 2, templateStore: LabelTemplateStore(repository: repo), repository: repo, isManager: true, online: () => true,
      )..onInit();
      await pumpApp(t, Scaffold(body: SingleChildScrollView(child: PrintLabelsBody(controller: c, sizeLibrary: lib()))));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pump();
      // the template's own size differs from the printer's 2 × 1 in: the list says what will print, and the preview is 2 × 1 in
      expect(c.effectiveSizeMm, (50.8, 25.4));
      expect((c.preview.value!.width, c.preview.value!.height), (408, 203));
      expect(find.byKey(const Key('labelTemplatePicker')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('labelTemplatePicker')), matching: find.textContaining('50.8 × 25.4 mm')), findsWidgets);
      expect(find.descendant(of: find.byKey(const Key('labelTemplatePicker')), matching: find.textContaining('50 × 30 mm')), findsNothing);
      // another size for this run: the text and the preview follow at once
      await tapKey(t, 'size_p40x30');
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pump();
      expect(c.effectiveSizeMm, (40.0, 30.0));
      expect(find.descendant(of: find.byKey(const Key('labelTemplatePicker')), matching: find.textContaining('40 × 30 mm')), findsWidgets);
      expect((c.preview.value!.width, c.preview.value!.height), (320, 240)); // 40 × 30 mm at 203 dpi
      // the A4 sheet shows the sheet cell instead
      c.setDestination(LabelDestination.sheet);
      expect(c.effectiveSizeMm, (c.sheetLayout.value.labelWmm.round().toDouble(), c.sheetLayout.value.labelHmm.round().toDouble()));
    });
  });

  group('layout scales with the label size', () {
    const item = LabelItem(name: 'Organic Coffee Beans 1kg', variant: 'Dark roast', priceMinor: 125000, barcode: '2000000000015');
    // the 2 × 1 in sticker design: name, price and barcode (the store name and the variant do not fit 25.4 mm)
    const sticker = LabelTemplate(id: 's', name: 'Sticker', showStoreName: false, showVariant: false);
    LabelJob build(double w, double h, {LabelTemplate? t}) => LabelLayout.build(t ?? sticker, item, dpi: 203, currency: 'PKR', exponent: 2, storeName: 'Corner Cafe', widthMm: w, heightMm: h);

    void inside(LabelJob j, double w, double h) {
      final wd = (w * 203 / 25.4).round(), hd = (h * 203 / 25.4).round();
      for (final e in j.elements) {
        expect(e.x, greaterThanOrEqualTo(0));
        expect(e.y, greaterThanOrEqualTo(0));
        if (e is LabelText) expect(e.x + (e.maxWidthDots ?? 0), lessThanOrEqualTo(wd));
        if (e is LabelBarcode) {
          expect(e.x + (e.type == LabelBarcodeType.ean13 ? 95 : 110) * e.moduleDots, lessThanOrEqualTo(wd));
          expect(e.y + e.heightDots + 2 + 18, lessThanOrEqualTo(hd)); // bars + the digits under them
        }
      }
    }

    test('2 × 1 in (50.8 × 25.4): everything inside, name + price + barcode kept, the barcode scannable', () {
      final j = build(50.8, 25.4);
      inside(j, 50.8, 25.4);
      final bc = j.elements.whereType<LabelBarcode>().single;
      expect(bc.moduleDots, greaterThanOrEqualTo(2));
      expect(bc.heightDots, greaterThanOrEqualTo(47)); // ≥ 6 mm
      expect(j.elements.whereType<LabelText>().where((e) => e.bold).length, 2); // name + price
      expect(LabelLayout.fitProblem(sticker, 50.8, 25.4), isNull);
    });

    test('a custom size (70 × 45) scales up: bigger bars, same rules, still inside', () {
      final small = build(50.8, 25.4), big = build(70, 45);
      inside(big, 70, 45);
      expect(big.elements.whereType<LabelBarcode>().single.heightDots, greaterThan(small.elements.whereType<LabelBarcode>().single.heightDots));
      expect(big.elements.whereType<LabelText>().length, greaterThanOrEqualTo(small.elements.whereType<LabelText>().length)); // more rows fit on a taller label
      expect(LabelLayout.fitProblem(LabelTemplate.builtinDefault, 70, 45), isNull);
    });

    test('4 × 6 in and 4 × 2 in (the 108 mm head) lay out inside their label', () {
      inside(build(101.6, 152.4), 101.6, 152.4);
      inside(build(101.6, 50.8), 101.6, 50.8);
    });

    test('warnings: too narrow for a scannable barcode, too short for the 6 mm barcode, rows left out', () {
      expect(LabelLayout.fitProblem(LabelTemplate.builtinDefault, 18, 30), contains('Too narrow'));
      expect(LabelLayout.fitProblem(LabelTemplate.builtinDefault, 50, 12), anyOf(contains('Too short'), contains('Not everything fits')));
      expect(LabelLayout.fitProblem(sticker, 50.8, 25.4), isNull);
      const all = LabelTemplate(id: 'a', name: 'a', showStoreName: true, showVariant: true, showPrice: true);
      expect(LabelLayout.fitProblem(all, 50.8, 20), contains('left out')); // store name + variant + price + a 6 mm barcode do not all fit 20 mm
      expect(LabelLayout.fitProblem(all, 50.8, 25.4), isNull); // … but with the 0.5 mm margin they do fit 25.4 mm
    });
  });
}
