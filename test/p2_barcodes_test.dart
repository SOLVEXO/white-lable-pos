// P2 barcodes on the till: generate for one item (manager approval on a cashier's till), inline check of a typed code, the bulk
// "generate missing barcodes" flow (dry run → confirm → apply, count changes, batches), capability gating. Fakes only — no network.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/modules/pos_catalog/controllers/pos_catalog_controller.dart';
import 'package:solvexo_pos/app/modules/pos_catalog/views/pos_catalog_view.dart';
import 'package:solvexo_pos/app/modules/pos_catalog_admin/controllers/catalog_admin_controllers.dart';
import 'package:solvexo_pos/app/modules/pos_catalog_admin/views/bulk_barcode_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_catalog_admin/views/catalog_admin_hub_view.dart';
import 'package:solvexo_pos/app/modules/pos_catalog_admin/views/new_product_view.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_catalog_admin_models.dart';
import 'package:solvexo_pos/core/design/design.dart';

import 'support/sale_harness.dart';

typedef _Gen = ({bool success, String? message, String? code, String? barcode});

void main() {
  SaleHarness.setUpAllShared();
  late MockPosRepository repo;
  const noCode = PosProductVariant(variantId: 'v1', sku: 'TEA-1', price: 10, stock: 8, isDefault: true);
  const withCode = PosProductVariant(variantId: 'v2', sku: 'TEA-2', barcode: '5901234123457', price: 10, stock: 8, isDefault: true);
  PosProductModel prod(PosProductVariant v) => PosProductModel(productId: 'p1', name: 'Tea', type: 'physical', categoryId: '', variants: [v]);

  setUp(() {
    SharedPreferences.setMockInitialValues({'store_id': 'store-1'});
    repo = MockPosRepository();
    final cats = MockCategoryRepository();
    when(() => cats.getCategories(storeId: any(named: 'storeId'))).thenAnswer((_) async => null);
    _cats = cats;
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features.assignAll({'barcodeGenerate'});
  });
  tearDown(() {
    ServerCapabilities.releaseTwo.value = null;
    ServerCapabilities.features.clear();
    Get.reset();
  });

  PosCatalogItemController item(PosProductVariant v, {bool manager = true}) => PosCatalogItemController(product: prod(v), variant: v, repository: repo, categories: _cats, storeId: 'store-1', isManager: manager);

  group('item edit', () {
    test('generate fills the field with the server code and never sends an approver for a manager', () async {
      when(() => repo.generateVariantBarcode('store-1', 'v1', approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: true, message: null, code: null, barcode: '2000000000015'));
      final c = item(noCode)..onInit();
      expect(c.canGenerateBarcode, isTrue);
      expect(await c.generateBarcode(), isTrue);
      expect(c.barcode.text, '2000000000015');
      expect(c.canGenerateBarcode, isFalse);
      verify(() => repo.generateVariantBarcode('store-1', 'v1', approverToken: null)).called(1);
    });

    test('an item that already has a barcode offers no generate; an older server does not either', () {
      expect(item(withCode).canGenerateBarcode, isFalse);
      ServerCapabilities.features.clear();
      expect(item(noCode).canGenerateBarcode, isFalse);
    });

    test('the server refusing (code exists) is shown and the field is left alone', () async {
      when(() => repo.generateVariantBarcode(any(), any(), approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: false, message: 'This item already has a barcode (123).', code: 'BARCODE_EXISTS', barcode: null));
      final c = item(noCode)..onInit();
      expect(await c.generateBarcode(), isFalse);
      expect(c.error.value, contains('already has a barcode'));
      expect(c.barcode.text, isEmpty);
    });

    test('a double tap sends one request', () async {
      final gate = Completer<_Gen>();
      when(() => repo.generateVariantBarcode(any(), any(), approverToken: any(named: 'approverToken'))).thenAnswer((_) => gate.future);
      final c = item(noCode)..onInit();
      final a = c.generateBarcode();
      expect(await c.generateBarcode(), isFalse);
      gate.complete((success: true, message: null, code: null, barcode: '2000000000015'));
      await a;
      verify(() => repo.generateVariantBarcode(any(), any(), approverToken: any(named: 'approverToken'))).called(1);
    });

    test('a typed bad barcode shows the server reason after the debounce and blocks save; a good one clears it', () async {
      when(() => repo.checkBarcode('store-1', '123')).thenAnswer((_) async => (success: true, valid: false, code: 'BAD_LENGTH', message: 'A barcode has 8, 12 or 13 digits.'));
      when(() => repo.checkBarcode('store-1', '5901234123457')).thenAnswer((_) async => (success: true, valid: true, code: null, message: null));
      final c = item(noCode)..onInit();
      c.barcode.text = '123';
      c.onBarcodeChanged('123');
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(c.barcodeError.value, 'A barcode has 8, 12 or 13 digits.');
      expect(await c.save(), isFalse);
      verifyNever(() => repo.updateCatalogVariant(any(), any(), any(), approverToken: any(named: 'approverToken')));
      c.barcode.text = '5901234123457';
      c.onBarcodeChanged('5901234123457');
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(c.barcodeError.value, isNull);
    });

    test('older server: typing never calls the check route', () async {
      ServerCapabilities.features.clear();
      final c = item(noCode)..onInit();
      c.barcode.text = '123';
      c.onBarcodeChanged('123');
      await Future<void>.delayed(const Duration(milliseconds: 700));
      verifyNever(() => repo.checkBarcode(any(), any()));
    });
  });

  group('bulk', () {
    BulkBarcodeController make() => BulkBarcodeController(repository: repo, storeId: 'store-1');
    void dry(int n) => when(() => repo.bulkGenerateBarcodes('store-1', dryRun: true)).thenAnswer((_) async => (success: true, message: null, code: null, data: {'dryRun': true, 'count': n}));

    test('dry run counts, apply sends the confirmed count and reports the total', () async {
      dry(3);
      when(() => repo.bulkGenerateBarcodes('store-1', dryRun: false, expectedCount: 3, approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: true, message: null, code: null, data: {'dryRun': false, 'generated': 3, 'remaining': 0}));
      final c = make();
      expect(await c.preview(), isTrue);
      expect(c.count.value, 3);
      expect(await c.apply(), isTrue);
      expect(c.generated.value, 3);
      expect(c.count.value, 0);
    });

    test('batches repeat with the remaining count until none are left', () async {
      dry(1200);
      when(() => repo.bulkGenerateBarcodes('store-1', dryRun: false, expectedCount: 1200, approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: true, message: null, code: null, data: {'generated': 500, 'remaining': 700}));
      when(() => repo.bulkGenerateBarcodes('store-1', dryRun: false, expectedCount: 700, approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: true, message: null, code: null, data: {'generated': 500, 'remaining': 200}));
      when(() => repo.bulkGenerateBarcodes('store-1', dryRun: false, expectedCount: 200, approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: true, message: null, code: null, data: {'generated': 200, 'remaining': 0}));
      final c = make();
      await c.preview();
      expect(await c.apply(), isTrue);
      expect(c.generated.value, 1200);
    });

    test('COUNT_CHANGED updates the count and asks to confirm again (nothing is applied blindly)', () async {
      dry(3);
      when(() => repo.bulkGenerateBarcodes('store-1', dryRun: false, expectedCount: 3, approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: false, message: 'The number changed (now 5).', code: 'COUNT_CHANGED', data: {'count': 5}));
      final c = make();
      await c.preview();
      expect(await c.apply(), isFalse);
      expect(c.count.value, 5);
      expect(c.error.value, isNotNull);
      verify(() => repo.bulkGenerateBarcodes('store-1', dryRun: false, expectedCount: 3, approverToken: any(named: 'approverToken'))).called(1);
    });

    test('nothing to do: apply sends nothing', () async {
      dry(0);
      final c = make();
      await c.preview();
      expect(await c.apply(), isFalse);
      verifyNever(() => repo.bulkGenerateBarcodes(any(), dryRun: false, expectedCount: any(named: 'expectedCount'), approverToken: any(named: 'approverToken')));
    });

    test('a refusal on the dry run (cashier) is shown in words', () async {
      when(() => repo.bulkGenerateBarcodes('store-1', dryRun: true)).thenAnswer((_) async => (success: false, message: 'Not allowed', code: 'POS_ACTION_FORBIDDEN', data: null));
      final c = make();
      expect(await c.preview(), isFalse);
      expect(c.error.value, isNotNull);
      expect(c.count.value, isNull);
    });
  });

  group('widgets', () {
    Future<void> pump(WidgetTester t, Widget w) async {
      t.view.physicalSize = const Size(390, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(theme: AppTheme.light, home: w)));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
    }

    testWidgets('item edit shows Generate barcode only without a code and fills the field', (t) async {
      when(() => repo.generateVariantBarcode(any(), any(), approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: true, message: null, code: null, barcode: '2000000000015'));
      final c = item(noCode);
      Get.put(c, tag: 'v1');
      await pump(t, PosCatalogItemView(product: prod(noCode), variant: noCode, controller: c));
      expect(find.byKey(const Key('catalogGenerateBarcode')), findsOneWidget);
      await t.tap(find.byKey(const Key('catalogGenerateBarcode')));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('2000000000015'), findsOneWidget);
      expect(find.byKey(const Key('catalogGenerateBarcode')), findsNothing);
      Get.reset();
      final c2 = item(withCode);
      Get.put(c2, tag: 'v2');
      await pump(t, PosCatalogItemView(product: prod(withCode), variant: withCode, controller: c2));
      expect(find.byKey(const Key('catalogGenerateBarcode')), findsNothing);
    });

    testWidgets('the hub row exists with the capability and is hidden on an older server', (t) async {
      await pump(t, const CatalogAdminHubView());
      expect(find.byKey(const Key('hubBulkBarcodes')), findsOneWidget);
      ServerCapabilities.features.clear();
      await pump(t, const CatalogAdminHubView());
      expect(find.byKey(const Key('hubBulkBarcodes')), findsNothing);
    });

    Future<Map<String, dynamic>> createWith(WidgetTester t, {bool toggleOff = false}) async {
      when(() => repo.getCatalogCategories('st1')).thenAnswer((_) async => <CatalogCategory>[]);
      when(() => repo.getModifierGroups('st1')).thenAnswer((_) async => ModifierGroups(const CatCur('USD', 2), const []));
      Map<String, dynamic>? sent;
      when(() => repo.createCatalogProduct('st1', any())).thenAnswer((i) async {
        sent = i.positionalArguments[1] as Map<String, dynamic>;
        return (success: false, code: 'X', message: 'stop', data: null);
      });
      final c = NewProductController(repository: repo, storeId: 'st1');
      Get.put(c, tag: 'np${toggleOff ? 'off' : 'on'}');
      await pump(t, NewProductView(controller: c));
      if (toggleOff) {
        await t.ensureVisible(find.byKey(const Key('prodAutoBarcodes')));
        await t.tap(find.byKey(const Key('prodAutoBarcodes')));
        await t.pump();
      }
      await t.enterText(find.byType(TextField).first, 'Juice');
      await t.enterText(find.byKey(const Key('varPrice_0')), '5');
      await t.ensureVisible(find.byKey(const Key('prodCreate')));
      await t.tap(find.byKey(const Key('prodCreate')));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      return sent!;
    }

    testWidgets('new product: "Generate barcodes automatically" is on by default and sent; off sends nothing; hidden on an older server', (t) async {
      expect((await createWith(t)).containsKey('generateBarcodes'), isTrue);
      Get.reset();
      expect((await createWith(t, toggleOff: true)).containsKey('generateBarcodes'), isFalse);
      Get.reset();
      ServerCapabilities.features.clear();
      final c = NewProductController(repository: repo, storeId: 'st1');
      Get.put(c, tag: 'npold');
      await pump(t, NewProductView(controller: c));
      expect(find.byKey(const Key('prodAutoBarcodes')), findsNothing);
    });

    testWidgets('bulk sheet: count → confirm button → done', (t) async {
      when(() => repo.bulkGenerateBarcodes('store-1', dryRun: true)).thenAnswer((_) async => (success: true, message: null, code: null, data: {'count': 2}));
      when(() => repo.bulkGenerateBarcodes('store-1', dryRun: false, expectedCount: 2, approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (success: true, message: null, code: null, data: {'generated': 2, 'remaining': 0}));
      await pump(t, Builder(builder: (ctx) => Scaffold(body: TextButton(key: const Key('open'), onPressed: () => showBulkBarcodeSheet(ctx, controller: BulkBarcodeController(repository: repo, storeId: 'store-1')), child: const Text('open')))));
      await t.tap(find.byKey(const Key('open')));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      expect(find.text('2 items have no barcode.'), findsOneWidget);
      await t.tap(find.byKey(const Key('bulkBarcodeApply')));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      expect(find.byKey(const Key('bulkBarcodeDone')), findsOneWidget);
    });
  });
}

late MockCategoryRepository _cats;
