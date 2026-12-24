// L11 (UI wiring) — Insights screen: sections from the server, "Create draft PO" through the supply route, the owner's e-mail opt-in, the home card.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/insights/insights_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_supply_models.dart';
import 'package:solvexo_pos/app/modules/pos_reports/views/insights_view.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/core/design/design.dart';

import 'support/sale_harness.dart';

Insights sample({bool cost = true}) => Insights.fromJson({
      'days': 30,
      'bestSellers': [{'variantId': 'v1', 'name': 'Rice', 'qty': 40}],
      'reorder': [
        {'variantId': 'v1', 'productId': 'p1', 'name': 'Rice', 'stock': 2, 'suggestedQty': 30, 'daysOfCover': 1.5, if (cost) 'unitCostMinor': 500},
        {'variantId': 'v2', 'productId': 'p2', 'name': 'Oil', 'stock': 0, 'suggestedQty': 10, if (cost) 'unitCostMinor': 900},
      ],
      'slowMovers': [], 'deadStock': [], 'marginAlerts': [],
    });

Future<void> mount(WidgetTester t, MockPosRepository repo) async {
  t.view.physicalSize = const Size(600, 3200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  addTearDown(Get.reset);
  await t.pumpWidget(GetMaterialApp(
    theme: AppTheme.light,
    home: InsightsView(repository: repo, storeId: 's1'),
    getPages: [GetPage(name: Routes.posSupplyOrder, page: () => const Scaffold(body: Text('PO PAGE')))],
  ));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> finish(WidgetTester t) async {
  for (var i = 0; i < 12; i++) { await t.pump(const Duration(seconds: 1)); }
}

void main() {
  SaleHarness.setUpAllShared();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  PurchaseOrder po() => const PurchaseOrder(id: 'po1', poNumber: 'PO-7', status: 'draft', supplierName: 'Acme');

  testWidgets('shows the reorder list and creates a DRAFT purchase order with the suggested quantities', (t) async {
    final repo = MockPosRepository();
    when(() => repo.insights('s1')).thenAnswer((_) async => sample());
    when(() => repo.getInsightsEmail('s1')).thenAnswer((_) async => null);
    when(() => repo.getSuppliers('s1')).thenAnswer((_) async => const SupplierList(suppliers: [Supplier(id: 'sup1', name: 'Acme')]));
    Map<String, dynamic>? sent;
    when(() => repo.createSupplyOrder('s1', any())).thenAnswer((i) async {
      sent = i.positionalArguments[1] as Map<String, dynamic>;
      return (success: true, message: null, code: null, order: po());
    });
    await mount(t, repo);
    expect(find.text('Rice'), findsWidgets);
    await t.ensureVisible(find.byKey(const Key('createDraftPo')));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('createDraftPo')));
    for (var i = 0; i < 6; i++) { await t.pump(const Duration(milliseconds: 200)); }
    await t.tap(find.byKey(const Key('pickSupplier_sup1')));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(sent!['supplierId'], 'sup1');
    expect(sent!['items'], [
      {'variantId': 'v1', 'quantityOrdered': 30, 'unitCostMinor': 500},
      {'variantId': 'v2', 'quantityOrdered': 10, 'unitCostMinor': 900},
    ]);
    expect(find.text('PO PAGE'), findsOneWidget);
    await finish(t);
  });

  testWidgets('costs hidden from the manager: the server drafts from its own low-stock list', (t) async {
    final repo = MockPosRepository();
    when(() => repo.insights('s1')).thenAnswer((_) async => sample(cost: false));
    when(() => repo.getInsightsEmail('s1')).thenAnswer((_) async => null);
    when(() => repo.getSuppliers('s1')).thenAnswer((_) async => const SupplierList(suppliers: [Supplier(id: 'sup1', name: 'Acme')]));
    when(() => repo.draftPoFromLowStock('s1', 'sup1', variantIds: any(named: 'variantIds'))).thenAnswer((_) async => (success: true, message: null, code: null, order: po()));
    await mount(t, repo);
    await t.ensureVisible(find.byKey(const Key('createDraftPo')));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('createDraftPo')));
    for (var i = 0; i < 6; i++) { await t.pump(const Duration(milliseconds: 200)); }
    await t.tap(find.byKey(const Key('pickSupplier_sup1')));
    await t.pump(const Duration(milliseconds: 400));
    verify(() => repo.draftPoFromLowStock('s1', 'sup1', variantIds: ['v1', 'v2'])).called(1);
    verifyNever(() => repo.createSupplyOrder(any(), any()));
    await finish(t);
  });

  testWidgets('the owner turns the end-of-day e-mail on; a manager sees it read-only', (t) async {
    final repo = MockPosRepository();
    when(() => repo.insights('s1')).thenAnswer((_) async => sample());
    when(() => repo.getInsightsEmail('s1')).thenAnswer((_) async => (enabled: false, to: 'o@shop.com', hour: 21, canEdit: true));
    when(() => repo.putInsightsEmail('s1', enabled: true, to: 'o@shop.com', hour: 21)).thenAnswer((_) async => (success: true, message: null));
    await mount(t, repo);
    await t.ensureVisible(find.byKey(const Key('insightsEmailSwitch')));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('insightsEmailSwitch')));
    await t.pump(const Duration(milliseconds: 300));
    verify(() => repo.putInsightsEmail('s1', enabled: true, to: 'o@shop.com', hour: 21)).called(1);
    await finish(t);
  });

  testWidgets('the owner picks the hour the e-mail goes out (saved with the current on/off); a manager cannot', (t) async {
    final repo = MockPosRepository();
    when(() => repo.insights('s1')).thenAnswer((_) async => sample());
    when(() => repo.getInsightsEmail('s1')).thenAnswer((_) async => (enabled: true, to: 'o@shop.com', hour: 21, canEdit: true));
    when(() => repo.putInsightsEmail('s1', enabled: true, to: 'o@shop.com', hour: 18)).thenAnswer((_) async => (success: true, message: null));
    await mount(t, repo);
    final dd = find.byType(DropdownButtonFormField<int>);
    await t.ensureVisible(dd);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(dd);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('18:00').last);
    await t.pump(const Duration(milliseconds: 400));
    verify(() => repo.putInsightsEmail('s1', enabled: true, to: 'o@shop.com', hour: 18)).called(1);
    await finish(t);
  });

  testWidgets('a manager sees the hour but cannot change it', (t) async {
    final ro = MockPosRepository();
    when(() => ro.insights('s1')).thenAnswer((_) async => sample());
    when(() => ro.getInsightsEmail('s1')).thenAnswer((_) async => (enabled: true, to: 'o@shop.com', hour: 21, canEdit: false));
    await mount(t, ro);
    expect(find.byKey(const Key('insightsEmailHourReadOnly'), skipOffstage: false), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<int>, skipOffstage: false), findsNothing);
    await finish(t);
  });

  testWidgets('the home card shows the end-of-day line and stays hidden when there is none', (t) async {
    final repo = MockPosRepository();
    when(() => repo.dailySummaryText('s1')).thenAnswer((_) async => 'Shop — today: 3 sales, Rs 900.');
    await t.pumpWidget(GetMaterialApp(theme: AppTheme.light, home: Scaffold(body: InsightsHomeCard(repository: repo, storeId: 's1'))));
    await t.pump();
    await t.pump();
    expect(find.text('Shop — today: 3 sales, Rs 900.'), findsOneWidget);
    final none = MockPosRepository();
    when(() => none.dailySummaryText('s1')).thenAnswer((_) async => null);
    await t.pumpWidget(GetMaterialApp(theme: AppTheme.light, home: Scaffold(body: InsightsHomeCard(key: const ValueKey('b'), repository: none, storeId: 's1'))));
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('insightsHomeCard')), findsNothing);
  });
}
