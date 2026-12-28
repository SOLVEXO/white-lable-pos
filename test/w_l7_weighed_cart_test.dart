// L7 (UI wiring) — selling by weight: the cart holds grams, prices per kg, sends kg to the server, a scale label adds the item with its weight,
// and the rules screen saves / reports collisions.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/promotions/promotion_cache.dart';
import 'package:solvexo_pos/app/data/scale/scale_barcode.dart';
import 'package:solvexo_pos/app/data/scale/scale_rules_cache.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/modules/pos_admin/views/scale_settings_view.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/pos_home_controller.dart';
import 'package:solvexo_pos/core/design/design.dart';

import 'support/sale_harness.dart';

PosProductModel apples() => PosProductModel(
  productId: 'ap',
  name: 'Apples',
  type: 'physical',
  categoryId: 'c1',
  variants: const [
    PosProductVariant(
      variantId: 'ap_v',
      sku: '12300',
      barcode: '2212300000005',
      price: 4.0,
      stock: 100,
      soldByWeight: true,
      isDefault: true,
    ),
  ],
);

void main() {
  SaleHarness.setUpAllShared();
  late SaleHarness h;
  late PosHomeController c;
  late PosProductModel ap;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PromotionCache.shared = PromotionCache(
      repository: MockPosRepository(),
      storeId: () async => 'store-1',
    );
    ScaleRulesCache.shared = ScaleRulesCache(
      repository: MockPosRepository(),
      storeId: () async => 'store-1',
    );
    h = SaleHarness();
    ap = apples();
    h.products = [ap, product('a')];
    h.putController();
    c = h.c;
    c.storeId.value = 'store-1';
    c.allProducts.assignAll(h.products);
  });
  tearDown(Get.reset);

  test(
    '350 g at 4.00/kg is 1.40; the server gets 0.35 kg; the line is not counted as 350 items',
    () {
      c.addWeighed(ap, ap.variants.first, 350);
      final line = c.cartItems.single;
      expect(line.byWeight, isTrue);
      expect(line.lineTotal, closeTo(1.4, 1e-9));
      expect(c.total, 1.4);
      expect(c.itemCount, 1);
      expect(line.qtyLabel, '0.350 kg');
      expect(line.receiptName, 'Apples 0.350 kg');
    },
  );

  test('weighing the same item again adds to the same line', () {
    c.addWeighed(ap, ap.variants.first, 350);
    c.addWeighed(ap, ap.variants.first, 150);
    expect(c.cartItems, hasLength(1));
    expect(c.cartItems.single.quantity.value, 500);
    expect(c.total, 2.0);
  });

  test(
    'tapping a weighed product asks for the weight (nothing is added on cancel)',
    () async {
      c.askWeight = (p, v, {initialGrams}) async => null;
      c.addToCart(ap, ap.variants.first);
      await Future<void>.delayed(Duration.zero);
      expect(c.cartItems, isEmpty);
      c.askWeight = (p, v, {initialGrams}) async => 720;
      c.addToCart(ap, ap.variants.first);
      await Future<void>.delayed(Duration.zero);
      expect(c.cartItems.single.quantity.value, 720);
    },
  );

  test(
    'a weight label on the scanner adds the item with the label weight (item matched by its scale code)',
    () async {
      final label = ScaleBarcodeParser.build(
        ScaleRule.defaults[1],
        '12300',
        450,
      ); // 22 12300 00450 c → 450 g
      expect(label.startsWith('22123000'), isTrue);
      await c.addProductByBarcode(label);
      expect(c.cartItems.single.quantity.value, 450);
      expect(c.total, 1.8);
    },
  );

  test(
    'FIX-11: a 0-weight label (the shelf label) ASKS for the weight — never adds 0 kg or a silent 1 kg',
    () async {
      var asked = 0;
      c.askWeight = (p, v, {initialGrams}) async {
        asked++;
        return null; // cashier cancels
      };
      await c.addProductByBarcode('2212300000005');
      expect(asked, 1);
      expect(c.cartItems, isEmpty);
      c.askWeight = (p, v, {initialGrams}) async {
        asked++;
        expect(initialGrams, isNull);
        return 720;
      };
      await c.addProductByBarcode('2212300000005');
      expect(asked, 2);
      expect(c.cartItems.single.quantity.value, 720);
    },
  );

  test(
    'FIX-11: a weighed item scanned by its plain item code (sku/barcode) asks for the weight',
    () async {
      c.askWeight = (p, v, {initialGrams}) async => 250;
      c.allProducts.assignAll([
        PosProductModel(
          productId: 'pl',
          name: 'Plain',
          type: 'physical',
          categoryId: 'c1',
          variants: const [
            PosProductVariant(
              variantId: 'pl_v',
              sku: 'PL',
              barcode: 'PLAIN-1',
              price: 4.0,
              stock: 100,
              soldByWeight: true,
              isDefault: true,
            ),
          ],
        ),
      ]);
      await c.addProductByBarcode('PLAIN-1');
      expect(c.cartItems.single.quantity.value, 250);
    },
  );

  test(
    'a price label buys the weight that price covers at the shelf price',
    () async {
      final label = ScaleBarcodeParser.build(
        ScaleRule.defaults[0],
        '12300',
        200,
      ); // 21 …: 2.00 → 500 g at 4.00/kg
      await c.addProductByBarcode(label);
      expect(c.cartItems.single.quantity.value, 500);
    },
  );

  test(
    'the sale payload carries kilograms, the weighed line cannot be exchanged',
    () {
      c.addWeighed(ap, ap.variants.first, 350);
      final items = c.buildItemsForTest();
      expect(items.single['qty'], 0.35);
      expect(items.single['unitPrice'], 4.0);
      // FIX-2b: the explicit marker (an exactly whole 2.000 kg is still a weight)
      expect(items.single, containsPair('soldBy', 'weight'));
      expect(items.single, containsPair('weightGrams', 350));
      expect(items.single, containsPair('pricePerKgMinor', 400));
    },
  );

  test('FIX-2b: exactly 2.000 kg carries weightGrams 2000 and qty 2.0', () {
    c.addWeighed(ap, ap.variants.first, 2000);
    final it = c.buildItemsForTest().single;
    expect((it['qty'], it['soldBy'], it['weightGrams']), (2.0, 'weight', 2000));
  });

  testWidgets(
    'rules screen: lists the rules, saves them, shows barcodes that collide with a scale prefix',
    (t) async {
      ServerCapabilities.releaseTwo.value = true;
      ServerCapabilities.features
        ..clear()
        ..add('scale');
      final repo = MockPosRepository();
      when(() => repo.getScale(any())).thenAnswer(
        (_) async => (
          rules: [
            <String, dynamic>{
              'prefix': '22',
              'mode': 'weight',
              'itemDigits': 5,
              'valueDigits': 5,
              'innerCheck': false,
              'weightUnitGrams': 1,
              'priceDecimals': 2,
            },
          ],
          isDefault: false,
          collisions: [(sku: 'OLD1', barcode: '2299999999991')],
        ),
      );
      List<Map<String, dynamic>>? saved;
      when(() => repo.putScale(any(), any())).thenAnswer((inv) async {
        saved = (inv.positionalArguments[1] as List)
            .cast<Map<String, dynamic>>();
        return (success: true, message: null);
      });
      final cache = ScaleRulesCache(
        repository: repo,
        storeId: () async => 'store-1',
      );
      t.view.physicalSize = const Size(800, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        GetMaterialApp(
          theme: AppTheme.light,
          home: ScaleSettingsView(repository: repo, cache: cache),
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('scalePrefix0')), findsOneWidget);
      expect(
        find.byKey(const Key('scaleCollision_2299999999991')),
        findsOneWidget,
      );
      await t.enterText(
        find.byKey(const Key('scaleTestBox')),
        ScaleBarcodeParser.build(ScaleRule.defaults[1], '12300', 450),
      );
      await t.ensureVisible(find.byKey(const Key('scaleTestRun')));
      await t.tap(find.byKey(const Key('scaleTestRun')));
      await t.pump();
      expect(find.textContaining('450'), findsWidgets);
      await t.ensureVisible(find.byKey(const Key('scaleSave')));
      await t.tap(find.byKey(const Key('scaleSave')));
      await t.pump(const Duration(milliseconds: 300));
      expect(saved?.single['prefix'], '22');
      ServerCapabilities.features.clear();
    },
  );
}
