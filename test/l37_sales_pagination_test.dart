// L3.7: the Sales list loads page 2 (and 3 …) — by scrolling to the bottom or with the "Load more" button — and the card's totals grow with it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/modules/pos_orders/controllers/pos_orders_controller.dart';
import 'package:solvexo_pos/app/modules/pos_orders/views/pos_orders_view.dart';

class _Repo extends Mock implements PosRepository {}

PosSaleModel _s(String id) => PosSaleModel.fromJson({
  '_id': id, 'saleNumber': 'POS-$id', 'storeId': 'store-1', 'sessionId': 's1', 'registerId': 'r', 'employeeId': 'e', 'status': 'completed', 'subtotal': 500.0, 'total': 500.0,
  'paymentMethod': 'cash', 'customerName': 'W', 'createdAt': '2026-12-23T10:00:00.000Z', 'items': [],
});

void main() {
  late _Repo repo;
  late List<int> pagesAsked;

  setUp(() {
    Get.testMode = true;
    Get.reset();
    SharedPreferences.setMockInitialValues({'store_id': 'store-1', 'pos_session_id': 's1'});
    repo = _Repo();
    pagesAsked = [];
    when(() => repo.getPosSettings(any())).thenAnswer((_) async => null);
    when(() => repo.getSales(storeId: any(named: 'storeId'), sessionId: any(named: 'sessionId'), employeeId: any(named: 'employeeId'), registerId: any(named: 'registerId'), page: any(named: 'page'), from: any(named: 'from'), to: any(named: 'to'), paymentMethod: any(named: 'paymentMethod'), status: any(named: 'status'))).thenAnswer((i) async {
      final p = i.namedArguments[#page] as int;
      pagesAsked.add(p);
      final n = p == 1 ? 20 : p == 2 ? 14 : 0;
      return (items: [for (var k = 0; k < n; k++) _s('$p-$k')], hasMore: p < 2, total: 34, totalPages: 2);
    });
  });

  tearDown(Get.reset);

  Future<PosOrdersController> pump(WidgetTester t) async {
    final c = Get.put(PosOrdersController(posRepository: repo));
    await t.pumpWidget(GetMaterialApp(home: Scaffold(body: PosOrdersView())));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pump(const Duration(milliseconds: 300));
    return c;
  }

  testWidgets('page 1 shows 20 and says more is not loaded; the Load more button fetches page 2 and the totals grow to the whole shift', (t) async {
    t.view.physicalSize = const Size(900, 2400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final c = await pump(t);
    expect(c.sales.length, 20);
    expect(c.totalSales, 10000);
    expect(find.textContaining('20 of 34 loaded'), findsOneWidget);

    final button = find.byKey(const Key('loadMoreSales'));
    await t.scrollUntilVisible(button, 400, scrollable: find.descendant(of: find.byWidgetPredicate((w) => w is SingleChildScrollView && w.controller == c.scrollController), matching: find.byType(Scrollable)).first);
    await t.tap(button);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(milliseconds: 300));
    expect(pagesAsked, [1, 2]);
    expect(c.sales.length, 34);
    expect(c.totalSales, 17000);
    expect(c.cashTotal, 17000);
    expect(find.textContaining('of 34 loaded'), findsNothing);
    expect(find.byKey(const Key('loadMoreSales')), findsNothing, reason: 'no more pages → no button');
  });

  testWidgets('scrolling to the bottom loads the next page by itself (once)', (t) async {
    t.view.physicalSize = const Size(900, 1600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final c = await pump(t);
    await t.drag(find.byWidgetPredicate((w) => w is SingleChildScrollView && w.controller == c.scrollController), const Offset(0, -20000));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(milliseconds: 300));
    expect(pagesAsked, [1, 2]);
    expect(c.sales.length, 34);
  });

  // FIX-8 regression: a whole shift (37 sales over three pages) must be reachable; the list must never stop at page 1, and it must page through the
  // CURRENT shift even when the shift id changed after the controller was created (it used to keep the id it read at construction).
  testWidgets('37 sales over 3 pages: scrolling reaches all 37 and the card says how many are loaded; a shift id changed later is picked up on refresh', (t) async {
    t.view.physicalSize = const Size(900, 1600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final sessionsAsked = <String?>[];
    when(() => repo.getSales(storeId: any(named: 'storeId'), sessionId: any(named: 'sessionId'), employeeId: any(named: 'employeeId'), registerId: any(named: 'registerId'), page: any(named: 'page'), from: any(named: 'from'), to: any(named: 'to'), paymentMethod: any(named: 'paymentMethod'), status: any(named: 'status'))).thenAnswer((i) async {
      final p = i.namedArguments[#page] as int;
      sessionsAsked.add(i.namedArguments[#sessionId] as String?);
      final n = p == 1 ? 15 : p == 2 ? 15 : p == 3 ? 7 : 0;
      return (items: [for (var k = 0; k < n; k++) _s('$p-$k')], hasMore: p < 3, total: 37, totalPages: 3);
    });
    final c = await pump(t);
    expect(c.sales.length, 15);
    expect(c.hasMore, isTrue);
    expect(find.textContaining('15 of 37 loaded'), findsOneWidget);
    for (var i = 0; i < 3 && c.hasMore; i++) {
      await t.drag(find.byWidgetPredicate((w) => w is SingleChildScrollView && w.controller == c.scrollController), const Offset(0, -20000));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(c.sales.length, 37);
    expect(c.hasMore, isFalse);
    expect(c.serverTotal.value, 37);
    expect(find.byKey(const Key('loadMoreSales')), findsNothing);
    expect(sessionsAsked.toSet(), {'s1'});

    // a new shift is opened later: the next refresh asks for THAT shift
    SharedPreferences.setMockInitialValues({'store_id': 'store-1', 'pos_session_id': 's2'});
    await t.runAsync(() => c.refreshData());
    await t.pump(const Duration(milliseconds: 300));
    expect(sessionsAsked.last, 's2');
  });
}
