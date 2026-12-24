// FIX-4: voiding a line the kitchen already has — manager approval + reason, a VOID slip / kitchen entry for the station, the bill is reduced,
// and an audit entry is queued for the server (kept while offline).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/components/reason_picker_sheet.dart';
import 'package:solvexo_pos/app/data/restaurant/kitchen_slip.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant_service.dart';
import 'package:solvexo_pos/app/modules/restaurant/kitchen_view.dart';
import 'package:solvexo_pos/app/data/restaurant/kitchen_feed.dart';
import 'package:solvexo_pos/app/modules/restaurant/ticket_view.dart';
import 'package:solvexo_pos/core/design/design.dart';

import 'support/sale_harness.dart';

const _setup = {
  'enabled': true,
  'floors': [
    {'id': 'f1', 'name': 'Ground', 'tables': [{'id': 't1', 'name': 'T1', 'seats': 4}]},
  ],
  'stations': [
    {'id': 'grill', 'name': 'Grill', 'categoryIds': ['c1']},
  ],
  'courses': ['Starter', 'Main'],
};

void main() {
  SaleHarness.setUpAllShared();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    ReasonPicker.testOverride = null;
    TicketView.approvalOverride = null;
  });

  late MockPosRepository repo;
  Future<(RestaurantService, Ticket)> sent({int qty = 2}) async {
    repo = MockPosRepository();
    when(() => repo.reportKitchenVoid(any(), any(), approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (answered: true, recorded: true));
    final s = RestaurantService(repository: repo, storeId: () async => 'store-1', profiles: () async => []);
    s.setup.value = RestaurantSetup.fromJson(_setup);
    final t = await s.openTable('t1');
    for (var i = 0; i < qty; i++) {
      await s.addLine(t.id, productId: 'a', variantId: 'a_v', name: 'Burger', unitMinor: 1000, categoryId: 'c1');
    }
    await s.sendToKitchen(t.id);
    return (s, t);
  }

  test('voiding a sent unit reduces the bill, queues a VOID entry for its station and audits it', () async {
    final (s, t) = await sent();
    final line = s.byId(t.id)!.lines.single;
    final problems = await s.voidSent(t.id, line.id, 1, reasonCode: 'customer_cancelled', reason: 'left', approverToken: 'mgr-token');
    expect(problems, isEmpty);
    final after = s.byId(t.id)!.lines.single;
    expect((after.qty, after.sentQty), (1, 1));
    final v = s.kitchen.last;
    expect(v.job.isVoid, isTrue);
    expect(v.job.station!.id, 'grill');
    expect(v.job.lines.single.qty, 1);
    expect(v.key, isNot(s.kitchen.first.key));
    await Future<void>.delayed(const Duration(milliseconds: 20)); // the audit goes out in the background
    final sent1 = verify(() => repo.reportKitchenVoid('store-1', captureAny(), approverToken: 'mgr-token')).captured.single as Map;
    expect(sent1, containsPair('reasonCode', 'customer_cancelled'));
    expect(sent1, containsPair('qty', 1));
    expect(sent1.containsKey('approver'), isFalse); // the token travels in the header only
  });

  test('the VOID slip says VOID first and names the station and table', () {
    final job = KitchenJob(station: const KitchenStation(id: 'g', name: 'Grill'), isVoid: true, ticketId: 'T#V1', tableId: 't1', kind: OrderKind.dineIn, lines: const [(name: 'Burger', qty: 1, course: 0, note: null)]);
    final lines = kitchenSlipLines(job, tableName: 'T1', time: '12:30');
    expect(lines.first, contains('VOID'));
    expect(lines, containsAll(['GRILL', 'TABLE T1', '1 x Burger']));
  });

  test('without a reason or an approval nothing is voided', () async {
    final (s, t) = await sent();
    final line = s.byId(t.id)!.lines.single;
    expect(await s.voidSent(t.id, line.id, 1, reasonCode: '', approverToken: 'x'), isNull);
    expect(await s.voidSent(t.id, line.id, 1, reasonCode: 'other', approverToken: ''), isNull);
    expect(s.byId(t.id)!.lines.single.qty, 2);
    expect(s.kitchen, hasLength(1));
  });

  test('all sent units voided removes the line; an unsent line cannot be voided', () async {
    final (s, t) = await sent();
    final line = s.byId(t.id)!.lines.single;
    await s.voidSent(t.id, line.id, 5, reasonCode: 'other', reason: 'x', approverToken: 'm'); // more than sent: capped
    expect(s.byId(t.id)!.lines, isEmpty);
    await s.addLine(t.id, productId: 'b', variantId: 'b_v', name: 'Fries', unitMinor: 500, categoryId: 'c1');
    final fries = s.byId(t.id)!.lines.single;
    expect(await s.voidSent(t.id, fries.id, 1, reasonCode: 'other', approverToken: 'm'), isNull);
  });

  test('offline: the audit stays queued and goes out on the next flush', () async {
    final (s, t) = await sent();
    var online = false;
    when(() => repo.reportKitchenVoid(any(), any(), approverToken: any(named: 'approverToken'))).thenAnswer((_) async => (answered: online, recorded: online));
    final line = s.byId(t.id)!.lines.single;
    await s.voidSent(t.id, line.id, 1, reasonCode: 'other', reason: 'x', approverToken: 'm');
    await Future<void>.delayed(const Duration(milliseconds: 30)); // the background attempt
    expect(await s.pendingVoidAudits(), 1);
    online = true;
    await s.flushVoidAudit();
    expect(await s.pendingVoidAudits(), 0);
  });

  testWidgets('the Void chip: asks the manager and a reason, then the kitchen screen shows the VOID', (t) async {
    t.view.physicalSize = const Size(900, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final (s, tk) = await sent(qty: 1);
    RestaurantService.shared = s;
    ReasonPicker.testOverride = (_) async => const PosReasonChoice('customer_cancelled', '');
    final asked = <String>[];
    TicketView.approvalOverride = (r) async {
      asked.add(r);
      return 'mgr-token';
    };
    await t.pumpWidget(GetMaterialApp(theme: AppTheme.light, home: TicketView(ticketId: tk.id, service: s)));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    final line = s.byId(tk.id)!.lines.single;
    await t.ensureVisible(find.byKey(Key('void_${line.id}')));
    await t.tap(find.byKey(Key('void_${line.id}')));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(asked.single, contains('Burger'));
    expect(s.kitchen.where((k) => k.job.isVoid), hasLength(1));
    Get.to(() => KitchenDisplayView(feed: LocalKitchenFeed(s), setup: s.setup.value));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    final key = s.kitchen.firstWhere((k) => k.job.isVoid).key;
    expect(find.byKey(Key('voidBanner_$key')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 12));
    Get.reset();
  });
}
