// Screenshot pass for P2 (barcodes) and P3 (labels) on the iOS simulator — real rendering, FAKE repository + printer transport (no sockets, no
// Bluetooth, no API, no database). usage: tool/shoot.sh integration_test/printing_p2p3_shots_test.dart docs/printing_p2p3_screens light
// ignore_for_file: avoid_print
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_catalog_admin_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_inventory_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/modules/pos_catalog/controllers/pos_catalog_controller.dart';
import 'package:solvexo_pos/app/modules/pos_catalog/views/pos_catalog_view.dart';
import 'package:solvexo_pos/app/modules/pos_catalog_admin/controllers/catalog_admin_controllers.dart';
import 'package:solvexo_pos/app/modules/pos_catalog_admin/views/bulk_barcode_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_catalog_admin/views/catalog_admin_hub_view.dart';
import 'package:solvexo_pos/app/modules/pos_catalog_admin/views/new_product_view.dart';
import 'package:solvexo_pos/app/modules/pos_inventory/controllers/inv_stock_list_controller.dart';
import 'package:solvexo_pos/app/modules/pos_inventory/views/inv_stock_list_view.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/labels/label_template_store.dart';
import 'package:solvexo_pos/app/printing/labels/label_templates_controller.dart';
import 'package:solvexo_pos/app/printing/labels/print_labels_controller.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';
import 'package:solvexo_pos/app/printing/ui/label_templates_view.dart';
import 'package:solvexo_pos/app/printing/ui/print_labels_sheet.dart';
import 'package:solvexo_pos/core/design/design.dart';

import '../test/printing/framework_test.dart' show FakeTransport;
import '../test/support/sale_harness.dart' show MockCategoryRepository, MockPosRepository;

class _Slow extends FakeTransport {
  @override
  Future<bool> write(List<int> bytes) async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    return super.write(bytes);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    await settle(t);
    print('SHOT $name');
    for (var i = 0; i < 16; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester t, Widget w, {bool scaffold = false}) async {
    await t.pumpWidget(const SizedBox());
    Get.reset();
    await t.pumpWidget(ResponsiveSizer(key: UniqueKey(), builder: (_, __, ___) => GetMaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.light, home: scaffold ? Scaffold(body: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: w))) : w)));
    await settle(t);
  }

  Future<void> tapKey(WidgetTester t, String k) async {
    await t.ensureVisible(find.byKey(Key(k)));
    await t.tap(find.byKey(Key(k)));
    await settle(t);
  }

  testWidgets('P2 + P3 screens', (t) async {
    SharedPreferences.setMockInitialValues({'store_id': 'st1'});
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features.assignAll({'barcodeGenerate', 'labelTemplates'});
    final repo = MockPosRepository();
    registerFallbackValue(<Map<String, dynamic>>[]);
    when(() => repo.getLabelTemplates(any())).thenAnswer((_) async => [
          const LabelTemplate(id: 'a', name: 'Shelf 50 × 30', widthMm: 50, heightMm: 30, isDefault: true, showSku: true),
          const LabelTemplate(id: 'b', name: 'Small 38 × 25', widthMm: 38, heightMm: 25, barcodeType: LabelBarcodeType.code128),
        ]);
    when(() => repo.putLabelTemplates(any(), any())).thenAnswer((_) async => (success: true, message: null));
    final cats = MockCategoryRepository();
    when(() => cats.getCategories(storeId: any(named: 'storeId'))).thenAnswer((_) async => null);

    // ── P2 ──
    const noCode = PosProductVariant(variantId: 'v1', sku: 'TEA-L', price: 12.5, stock: 8, isDefault: true);
    const product = PosProductModel(productId: 'p1', name: 'Darjeeling Tea 250 g', type: 'physical', categoryId: '', variants: [noCode]);
    when(() => repo.generateVariantBarcode(any(), any(), approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: true, message: null, code: null, barcode: '2000000000015'));
    when(() => repo.checkBarcode(any(), any())).thenAnswer((_) async => (success: true, valid: false, code: 'BARCODE_TAKEN', message: 'Barcode 5901234123457 is already used by Green Tea (GT-1) in this store.'));
    var c1 = PosCatalogItemController(product: product, variant: noCode, repository: repo, categories: cats, storeId: 'st1', isManager: true);
    Get.put(c1, tag: 'v1');
    await show(t, PosCatalogItemView(product: product, variant: noCode, controller: c1));
    await shot(t, 'p2_01_item_edit_generate_button');
    await tapKey(t, 'catalogGenerateBarcode');
    await shot(t, 'p2_02_item_edit_generated');
    c1 = PosCatalogItemController(product: product, variant: noCode, repository: repo, categories: cats, storeId: 'st1', isManager: true);
    await show(t, PosCatalogItemView(product: product, variant: noCode, controller: c1));
    await t.enterText(find.byKey(const Key('catalogBarcode')), '5901234123457');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 900)));
    await shot(t, 'p2_03_item_edit_typed_code_taken');

    when(() => repo.getCatalogCategories('st1')).thenAnswer((_) async => const [CatalogCategory(id: 'c1', name: 'Drinks')]);
    when(() => repo.getModifierGroups('st1')).thenAnswer((_) async => const ModifierGroups(CatCur('PKR', 2), []));
    final np = NewProductController(repository: repo, storeId: 'st1');
    Get.put(np, tag: 'np');
    await show(t, NewProductView(controller: np));
    await t.enterText(find.byType(TextField).first, 'Darjeeling Tea 250 g');
    await t.enterText(find.byKey(const Key('varPrice_0')), '1250');
    await t.ensureVisible(find.byKey(const Key('prodAutoBarcodes')));
    await shot(t, 'p2_04_new_product_auto_barcodes');

    await show(t, const CatalogAdminHubView());
    await shot(t, 'p2_05_hub_generate_missing_row');
    when(() => repo.bulkGenerateBarcodes('st1', dryRun: true)).thenAnswer((_) async => (success: true, message: null, code: null, data: {'count': 37}));
    when(() => repo.bulkGenerateBarcodes('st1', dryRun: false, expectedCount: 37, approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: true, message: null, code: null, data: {'generated': 37, 'remaining': 0}));
    await show(t, Builder(builder: (ctx) => Scaffold(body: Center(child: TextButton(key: const Key('open'), onPressed: () => showBulkBarcodeSheet(ctx, controller: BulkBarcodeController(repository: repo, storeId: 'st1')), child: const Text('Generate missing barcodes'))))));
    await tapKey(t, 'open');
    await shot(t, 'p2_06_bulk_confirm_count');
    await tapKey(t, 'bulkBarcodeApply');
    await shot(t, 'p2_07_bulk_done');

    // ── P3 ──
    const items = [
      LabelItem(name: 'Darjeeling Tea 250 g', variant: 'Loose leaf', priceMinor: 125000, barcode: '2000000000015', sku: 'TEA-L', qty: 12, variantId: 'v1'),
      LabelItem(name: 'Green Tea Box', variant: '25 bags', priceMinor: 89900, barcode: '5901234123457', sku: 'GT-1', qty: 6, variantId: 'v2'),
      LabelItem(name: 'Honey 500 g', priceMinor: 64000, sku: 'HON-5', qty: 4, variantId: 'v3'),
    ];
    final slow = _Slow();
    final printer = ThermalPrinterService(transport: FakeTransport(), networkTransport: slow, reconnectDelay: Duration.zero, platform: PrintPlatform.ios);
    printer.profiles.assignAll([const PrinterProfile(id: 'l1', name: 'POSPRO label', role: PrinterRole.label, route: PrinterRoute.network, address: '192.168.1.60:9100', language: PrinterLanguage.tspl, widthMm: 50, heightMm: 30)]);
    PrintLabelsController mk({bool withPrinter = true}) {
      final p = withPrinter ? printer : ThermalPrinterService(transport: FakeTransport(), networkTransport: FakeTransport(), platform: PrintPlatform.ios);
      return PrintLabelsController(items: items, printer: p, storeId: 'st1', storeName: 'Corner Cafe', currency: 'PKR', exponent: 2, templateStore: LabelTemplateStore(repository: repo))..onInit();
    }

    var lc = mk();
    await show(t, PrintLabelsBody(controller: lc), scaffold: true);
    await shot(t, 'p3_01_print_labels_label_printer');
    unawaited(lc.run());
    await t.pump(const Duration(milliseconds: 900));
    await shot(t, 'p3_02_batch_progress_with_cancel');
    lc.cancel();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1500)));
    await shot(t, 'p3_03_batch_cancelled');

    lc = mk(withPrinter: false);
    await show(t, PrintLabelsBody(controller: lc), scaffold: true);
    lc.setStart(26);
    await shot(t, 'p3_04_a4_sticker_sheet_start_position');

    final tc = LabelTemplatesController(store: LabelTemplateStore(repository: repo), storeId: 'st1')..onInit();
    await show(t, LabelTemplatesView(controller: tc));
    await shot(t, 'p3_05_template_editor');
    await t.ensureVisible(find.byKey(const Key('tplSize_custom')));
    await t.tap(find.byKey(const Key('tplSize_custom')));
    await settle(t);
    await t.ensureVisible(find.byKey(const Key('tplShowSku')));
    await shot(t, 'p3_06_template_custom_size');

    final inv = InvStockListController(repository: repo, storeId: 'st1');
    await show(t, InvStockListView(controller: inv));
    inv.items.assignAll(const [
      InvRow(variantId: 'v1', productId: 'p1', productName: 'Darjeeling Tea 250 g', sku: 'TEA-L', barcode: '2000000000015', priceMinor: 125000, stock: 24),
      InvRow(variantId: 'v2', productId: 'p2', productName: 'Green Tea Box', sku: 'GT-1', barcode: '5901234123457', priceMinor: 89900, stock: 9),
      InvRow(variantId: 'v3', productId: 'p3', productName: 'Honey 500 g', sku: 'HON-5', priceMinor: 64000, stock: 3, low: true),
    ]);
    await settle(t);
    inv.toggleSelected('v1');
    inv.toggleSelected('v3');
    await shot(t, 'p3_07_stock_list_select_for_labels');

    // price change → reprint prompt
    when(() => repo.updateCatalogVariant('st1', 'v1', any(), approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: true, message: null, code: null, data: null));
    final pc = PosCatalogItemController(product: product, variant: noCode, repository: repo, categories: cats, storeId: 'st1', isManager: true);
    Get.put(pc, tag: 'v1');
    await show(t, PosCatalogItemView(product: product, variant: noCode, controller: pc));
    await t.enterText(find.byKey(const Key('catalogPrice')), '14');
    await tapKey(t, 'catalogSave');
    await shot(t, 'p3_08_price_changed_reprint_prompt');
  });
}
