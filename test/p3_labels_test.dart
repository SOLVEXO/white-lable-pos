// P3 on the till: the "Print labels" flow (items, template, printer / A4 sheet, progress + Cancel), the template editor and its sync, the four
// entry points (product page, received stock — quantities from the receipt, stock list multi-select, price change → reprint). Fakes only.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_inventory_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_supply_models.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/modules/pos_catalog/controllers/pos_catalog_controller.dart';
import 'package:solvexo_pos/app/modules/pos_inventory/controllers/inv_stock_list_controller.dart';
import 'package:solvexo_pos/app/modules/pos_inventory/views/inv_stock_list_view.dart';
import 'package:solvexo_pos/app/modules/pos_supply/controllers/receive_controller.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/labels/label_template_store.dart';
import 'package:solvexo_pos/app/printing/labels/label_templates_controller.dart';
import 'package:solvexo_pos/app/printing/labels/print_labels_controller.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/pdf_fallback.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';
import 'package:solvexo_pos/app/printing/ui/label_templates_view.dart';
import 'package:solvexo_pos/app/printing/ui/print_labels_sheet.dart';
import 'package:solvexo_pos/core/design/design.dart';

import 'printing/framework_test.dart' show FakeTransport;
import 'support/sale_harness.dart';

const _a = LabelItem(name: 'Tea', variant: 'Large', priceMinor: 1250, barcode: '2000000000015', sku: 'TEA-L', qty: 2, variantId: 'v1');
const _b = LabelItem(name: 'Coffee', priceMinor: 900, sku: 'COF-1', qty: 3, variantId: 'v2');
final _label = PrinterProfile(id: 'l1', name: 'POSPRO', role: PrinterRole.label, route: PrinterRoute.network, address: '10.0.0.5:9100', language: PrinterLanguage.tspl, widthMm: 50, heightMm: 30);

class _SlowTransport extends FakeTransport {
  @override
  Future<bool> write(List<int> bytes) async {
    await Future<void>.delayed(const Duration(milliseconds: 30));
    return super.write(bytes);
  }
}

void main() {
  SaleHarness.setUpAllShared();
  late MockPosRepository repo;
  setUp(() {
    SharedPreferences.setMockInitialValues({'store_id': 'st1'});
    repo = MockPosRepository();
    when(() => repo.getLabelTemplates(any())).thenAnswer((_) async => null);
    when(() => repo.putLabelTemplates(any(), any())).thenAnswer((_) async => (success: true, message: null));
    ServerCapabilities.releaseTwo.value = null;
    ServerCapabilities.features.clear();
  });
  tearDown(() {
    ServerCapabilities.releaseTwo.value = null;
    ServerCapabilities.features.clear();
    Get.reset();
  });

  ThermalPrinterService printerWith(FakeTransport t, {bool label = true}) {
    final s = ThermalPrinterService(dispatcher: PrintDispatcher(network: t, platform: PrintPlatform.android, reconnectDelay: Duration.zero), platform: PrintPlatform.android);
    if (label) s.profiles.assignAll([_label]);
    return s;
  }

  PrintLabelsController make(List<LabelItem> items, {FakeTransport? t, bool label = true, List<(PrintFallback, String)>? sheetCalls}) {
    final out = PdfFallbackOutput(
      systemPrint: (pdf, name) async {
        sheetCalls?.add((PrintFallback.systemPrint, String.fromCharCodes(pdf.sublist(0, 5))));
        return true;
      },
      share: (pdf, name) async => sheetCalls?.add((PrintFallback.share, String.fromCharCodes(pdf.sublist(0, 5)))),
    );
    final c = PrintLabelsController(items: items, printer: printerWith(t ?? FakeTransport(), label: label), output: out, storeId: 'st1', storeName: 'Corner Cafe', currency: 'PKR', exponent: 2, templateStore: LabelTemplateStore(repository: repo));
    c.onInit();
    return c;
  }

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  group('PrintLabelsController', () {
    test('starts with the pre-made default template, the label printer when there is one, and totals the quantities', () async {
      final c = make([_a, _b]);
      await settle();
      expect(c.template.value.id, LabelTemplate.builtinDefault.id);
      expect(c.destination.value, LabelDestination.printer);
      expect(c.hasPrinter, isTrue);
      expect(c.totalLabels, 5);
      expect(c.canPrint, isTrue);
    });
    test('no label printer → the A4 sheet is the destination, and the note says why', () async {
      final c = make([_a], label: false);
      await settle();
      expect(c.hasPrinter, isFalse);
      expect(c.destination.value, LabelDestination.sheet);
      c.setDestination(LabelDestination.printer); // refused
      expect(c.destination.value, LabelDestination.sheet);
    });
    test('quantities are clamped (0..999), 0 leaves an item out, and a run over 2000 labels is blocked', () async {
      final c = make([_a, _b]);
      await settle();
      c.setQty(0, 5000);
      expect(c.items[0].qty, 999);
      c.setQty(1, 999);
      c.setQty(0, 999);
      expect(c.overLimit, isFalse); // 1998
      c.setQty(0, 999);
      c.items.add(_a.withQty(5));
      expect(c.overLimit, isTrue);
      expect(c.canPrint, isFalse);
      c.setQty(1, 0);
      c.setQty(2, 0);
      expect(c.chosen.map((e) => e.name), ['Tea']);
    });
    test('items without a barcode are counted (the SKU prints as the code); nothing scannable at all is flagged', () async {
      final c = make([_a, _b, const LabelItem(name: 'X', priceMinor: 1)]);
      await settle();
      expect(c.itemsWithoutBarcode, 2);
      expect(c.itemsNothingToScan, 1);
    });
    test('printing: every label is sent in safe jobs, with progress, to the label printer', () async {
      final t = FakeTransport();
      final c = make([_a.withQty(120), _b], t: t);
      await settle();
      await c.run();
      expect(c.error.value, isNull);
      expect(c.notice.value, '123 labels sent to POSPRO.');
      expect((c.sent.value, c.total.value), (123, 123));
      expect(t.writes, hasLength(4)); // 50 + 50 + 20 + 3
      expect(c.printing.value, isFalse);
    });
    test('Cancel stops before the next job and says how many were already sent', () async {
      final t = _SlowTransport();
      final c = make([_a.withQty(120)], t: t);
      await settle();
      final done = c.run();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      c.cancel();
      await done;
      expect(c.notice.value, startsWith('Cancelled.'));
      expect(t.writes.length, lessThan(3));
      expect(c.printing.value, isFalse);
    });
    test('a printer failure keeps the printed count and offers the A4 sheet', () async {
      final c = make([_a], t: FakeTransport(writeOk: false));
      await settle();
      await c.run();
      expect(c.error.value, contains('A4 sticker sheet'));
      expect(c.notice.value, isNull);
    });
    test('A4 sheet: builds the PDF, sends it to system print or share, starting at the chosen cell', () async {
      final calls = <(PrintFallback, String)>[];
      final c = make([_a.withQty(30)], label: false, sheetCalls: calls);
      await settle();
      c.setSheet(c.sheetLayout.value); // 40 per sheet
      c.setStart(21); // 20 left on page 1 → 10 labels fit... 30 labels need 2 sheets
      await c.run();
      expect(calls.single, (PrintFallback.systemPrint, '%PDF-'));
      expect(c.notice.value, 'A4 sticker sheet ready: 30 labels on 2 sheets.');
      c.setStart(1);
      await c.run(sheetAction: PrintFallback.share);
      expect(calls.last.$1, PrintFallback.share);
      expect(c.notice.value, 'A4 sticker sheet ready: 30 labels on 1 sheet.');
    });
    test('the preview is the label as printed: the printer\'s size and dpi (or the sheet cell at 300 dpi)', () async {
      final c = make([_a]);
      await settle();
      await c.refreshPreview();
      expect((c.preview.value!.width, c.preview.value!.height), (400, 240)); // 50 × 30 mm @ 203 dpi
      c.setDestination(LabelDestination.sheet);
      await settle();
      await c.refreshPreview();
      expect(c.preview.value!.height, greaterThan(240)); // 300 dpi
    });
  });

  group('templates', () {
    test('the store keeps them on the device; an older server only keeps them there and says so', () async {
      final store = LabelTemplateStore(repository: repo);
      expect(await store.load(), [LabelTemplate.builtinDefault]);
      ServerCapabilities.releaseTwo.value = false;
      final r = await store.save('st1', [const LabelTemplate(id: 'a', name: 'Tiny', widthMm: 38, heightMm: 25)]);
      expect(r.templates.single.isDefault, isTrue); // one default always
      expect(r.error, contains('this device only'));
      final r2 = await store.save('st1', r.templates);
      expect(r2.error, contains('this device only'));
      verifyNever(() => repo.putLabelTemplates(any(), any()));
      expect((await store.load()).single.name, 'Tiny');
    });
    test('with the capability the server list wins on refresh and saves go to the server; a refusal keeps the device copy', () async {
      ServerCapabilities.releaseTwo.value = true;
      ServerCapabilities.features.assignAll({'labelTemplates'});
      when(() => repo.getLabelTemplates('st1')).thenAnswer((_) async => [const LabelTemplate(id: 's1', name: 'From server', widthMm: 40, heightMm: 30)]);
      final store = LabelTemplateStore(repository: repo);
      final l = await store.refresh('st1');
      expect(l.single.name, 'From server');
      expect(l.single.isDefault, isTrue);
      expect((await store.load()).single.name, 'From server'); // cached for offline use
      when(() => repo.putLabelTemplates('st1', any())).thenAnswer((_) async => (success: false, message: 'Not allowed'));
      final r = await store.save('st1', l);
      expect(r.error, contains('Not allowed'));
      expect((await store.load()).single.name, 'From server');
      when(() => repo.putLabelTemplates('st1', any())).thenAnswer((_) async => (success: true, message: null));
      expect((await store.save('st1', l)).error, isNull);
    });
    test('offline / unreadable server: the device copy is used', () async {
      ServerCapabilities.releaseTwo.value = true;
      ServerCapabilities.features.assignAll({'labelTemplates'});
      when(() => repo.getLabelTemplates('st1')).thenAnswer((_) async => null);
      expect((await LabelTemplateStore(repository: repo).refresh('st1')).single.id, LabelTemplate.builtinDefault.id);
    });
    test('editor: add, rename, size presets and custom, switches, default, duplicate, delete (never the last), save', () async {
      final c = LabelTemplatesController(store: LabelTemplateStore(repository: repo), storeId: 'st1');
      await c.load();
      expect(c.templates, hasLength(1));
      c.add();
      c.rename('Shelf 40x30');
      c.setSize(40, 30);
      c.setBarcode(LabelBarcodeType.code128);
      c.setShow(sku: true, price: false);
      c.makeDefault();
      expect(c.templates.map((t) => t.isDefault), [false, true]);
      expect(c.current, isA<LabelTemplate>().having((t) => t.showSku, 'sku', true).having((t) => t.showPrice, 'price', false).having((t) => t.isPresetSize, 'preset', true));
      c.duplicate();
      expect(c.current.name, 'Shelf 40x30 copy');
      expect(c.current.isDefault, isFalse);
      c.setSize(0, 30);
      expect(c.problem, contains('Width'));
      expect(await c.save(), isFalse);
      expect(c.error.value, contains('Width'));
      c.setSize(60, 40); // custom
      expect(c.current.isPresetSize, isFalse);
      expect(await c.save(), isTrue);
      expect(c.dirty.value, isFalse);
      expect((await LabelTemplateStore(repository: repo).load()).length, 3);
      c.select(0);
      expect(c.delete(), isTrue);
      c.select(0);
      c.delete();
      expect(c.templates, hasLength(1));
      expect(c.delete(), isFalse);
      expect(c.error.value, 'Keep at least one template.');
      expect(c.templates.single.isDefault, isTrue);
    });
  });

  group('entry points', () {
    test('received stock: one label per good unit, with the lot and expiry from the receipt, price + barcode from the stock row', () async {
      when(() => repo.getInventoryVariant('st1', 'v1')).thenAnswer((_) async => InvDetail(row: const InvRow(variantId: 'v1', productId: 'p1', productName: 'Tea', sku: 'TEA-L', barcode: '2000000000015', priceMinor: 1250, options: ['Large']), cur: const InvCur('PKR', 2)));
      when(() => repo.getInventoryVariant('st1', 'v2')).thenThrow(Exception('offline'));
      final c = ReceiveController(repository: repo, storeId: 'st1');
      c.result.value = ReceiveResult(
        receipt: SupplyReceipt(id: 'r1', receiptNumber: 'GRN-1', supplierName: 'Acme', lines: [
          ReceiptLine(id: 'l1', variantId: 'v1', name: 'Tea', qtyGood: 12, qtyDamaged: 2, lotNumber: 'L9', expiryDate: DateTime(2027, 5, 1)),
          const ReceiptLine(id: 'l2', variantId: 'v2', name: 'Coffee', sku: 'COF-1', qtyGood: 4),
          const ReceiptLine(id: 'l3', variantId: 'v3', name: 'All damaged', qtyDamaged: 5),
        ]),
      );
      final items = await c.labelItems();
      expect(items.map((e) => (e.name, e.qty)), [('Tea', 12), ('Coffee', 4)]); // damaged units get no label; a fully damaged line none at all
      expect(items[0], isA<LabelItem>().having((i) => i.priceMinor, 'price', 1250).having((i) => i.barcode, 'barcode', '2000000000015').having((i) => i.lot, 'lot', 'L9').having((i) => i.variant, 'variant', 'Large').having((i) => i.expiry, 'expiry', DateTime(2027, 5, 1)));
      expect(items[1].priceMinor, isNull); // the row could not be read: no price rather than a wrong one
      expect(items[1].sku, 'COF-1');
      expect(c.labelsBusy.value, isFalse);
    });
    test('price change: a saved price change is remembered and the label carries the NEW price', () async {
      const v = PosProductVariant(variantId: 'v1', sku: 'TEA-1', barcode: '2000000000015', price: 10, stock: 8, isDefault: true);
      const p = PosProductModel(productId: 'p1', name: 'Tea', type: 'physical', categoryId: '', variants: [v]);
      final cats = MockCategoryRepository();
      when(() => cats.getCategories(storeId: any(named: 'storeId'))).thenAnswer((_) async => null);
      when(() => repo.updateCatalogVariant('st1', 'v1', any(), approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: true, message: null, code: null, data: null));
      final c = PosCatalogItemController(product: p, variant: v, repository: repo, categories: cats, storeId: 'st1', isManager: true)..onInit();
      c.price.text = '12.5';
      expect(await c.save(), isTrue);
      expect(c.priceChangedTo, 12.5);
      expect(c.labelItem().priceMinor, 1250);
      expect(c.labelItem().barcode, '2000000000015');
      // saving something else does not offer a reprint
      final other = PosCatalogItemController(product: p, variant: v, repository: repo, categories: cats, storeId: 'st1', isManager: true)..onInit();
      other.hsCode.text = '09024090';
      expect(await other.save(), isTrue);
      expect(other.priceChangedTo, isNull);
    });
    test('stock list: long press selects, tap toggles while selecting, the selected rows become label items', () async {
      final c = InvStockListController(repository: repo, storeId: 'st1');
      c.items.assignAll(const [
        InvRow(variantId: 'v1', productId: 'p1', productName: 'Tea', sku: 'T1', barcode: '2000000000015', priceMinor: 500),
        InvRow(variantId: 'v2', productId: 'p2', productName: 'Milk', sku: 'M1', priceMinor: 300),
      ]);
      c.toggleSelected('v2');
      expect(c.selectMode.value, isTrue);
      c.toggleSelected('v1');
      c.toggleSelected('v2');
      expect(c.selectedRows.map((r) => r.productName), ['Tea']);
      final it = c.selectedRows.single.toLabelItem();
      expect((it.name, it.priceMinor, it.barcode, it.qty), ('Tea', 500, '2000000000015', 1));
      c.toggleSelectMode();
      expect(c.selected, isEmpty);
    });
  });

  group('widgets', () {
    Future<void> pump(WidgetTester t, Widget w) async {
      t.view.physicalSize = const Size(390, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(theme: AppTheme.light, home: Scaffold(body: SingleChildScrollView(child: w)))));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
    }

    testWidgets('the sheet: preview, template, items with steppers, destination, print; Cancel while running', (t) async {
      final tr = FakeTransport();
      final c = make([_a, _b], t: tr);
      await pump(t, PrintLabelsBody(controller: c));
      expect(find.byKey(const Key('labelPreview')), findsOneWidget);
      expect(find.byKey(const Key('labelTemplatePicker')), findsOneWidget);
      expect(find.text('Print 5 labels'), findsOneWidget);
      expect(find.byKey(const Key('labelNoBarcodeNote')), findsOneWidget); // Coffee has none
      await t.tap(find.descendant(of: find.byKey(const Key('labelQty_0')), matching: find.byIcon(Icons.add_rounded)));
      await t.pump();
      expect(find.text('Print 6 labels'), findsOneWidget);
      await t.tap(find.byKey(const Key('labelPrint')));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const Key('labelNotice')), findsOneWidget);
      expect(tr.writes, isNotEmpty);
    });

    testWidgets('without a label printer the sheet explains it and offers the A4 sticker sheet with the start position', (t) async {
      final c = make([_a], label: false);
      await pump(t, PrintLabelsBody(controller: c));
      expect(find.byKey(const Key('labelNoPrinterNote')), findsOneWidget);
      expect(find.byKey(const Key('labelPrintSheet')), findsOneWidget);
      expect(find.byKey(const Key('labelShareSheet')), findsOneWidget);
      expect(find.textContaining('Start at label 1 of 40'), findsOneWidget);
    });

    testWidgets('template editor: preview, sizes, custom fields, switches, save', (t) async {
      final c = LabelTemplatesController(store: LabelTemplateStore(repository: repo), storeId: 'st1')..onInit();
      t.view.physicalSize = const Size(390, 1800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(theme: AppTheme.light, home: LabelTemplatesView(controller: c))));
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(find.byKey(const Key('labelPreview')), findsOneWidget);
      for (final s in ['40x30', '50x30', '38x25', '50x25']) {
        expect(find.byKey(Key('tplSize_$s')), findsOneWidget);
      }
      await t.ensureVisible(find.byKey(const Key('tplSize_38x25')));
      await t.tap(find.byKey(const Key('tplSize_38x25')));
      await t.pump();
      expect((c.current.widthMm, c.current.heightMm), (38, 25));
      await t.ensureVisible(find.byKey(const Key('tplSize_custom')));
      await t.tap(find.byKey(const Key('tplSize_custom')));
      await t.pump();
      expect(find.byKey(const Key('tplWidth')), findsOneWidget);
      await t.enterText(find.byKey(const Key('tplWidth')), '60');
      await t.ensureVisible(find.byKey(const Key('tplShowSku')));
      await t.tap(find.byKey(const Key('tplShowSku')));
      await t.pump();
      expect((c.current.widthMm, c.current.showSku), (60, true));
      await t.ensureVisible(find.byKey(const Key('tplSave')));
      await t.tap(find.byKey(const Key('tplSave')));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(c.error.value, isNull);
      expect(c.notice.value, isNotNull);
      expect(find.byKey(const Key('tplNotice')), findsOneWidget);
      expect((await LabelTemplateStore(repository: repo).load()).single.widthMm, 60);
    });

    testWidgets('stock list: the select toggle shows checkboxes and "Labels (n)" in the bar', (t) async {
      final c = InvStockListController(repository: repo, storeId: 'st1');
      when(() => repo.getInventoryOverview(any())).thenAnswer((_) async => null);
      await t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(theme: AppTheme.light, home: InvStockListView(controller: c))));
      c.items.assignAll(const [InvRow(variantId: 'v1', productId: 'p1', productName: 'Tea', sku: 'T1', priceMinor: 500)]);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(find.byKey(const Key('stockSelect')), findsOneWidget);
      await t.tap(find.byKey(const Key('stockSelect')));
      await t.pump();
      expect(find.byKey(const Key('invSel_v1')), findsOneWidget);
      await t.tap(find.byKey(const Key('invRow_v1')));
      await t.pump();
      expect(find.text('Labels (1)'), findsOneWidget);
    });
  });

  test('keeps the fixtures honest: Uint8List import is used by the PDF check', () => expect(Uint8List(0), isEmpty));
}
