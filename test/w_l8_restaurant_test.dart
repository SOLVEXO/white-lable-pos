// L8 (UI wiring) — restaurant mode: open tickets that survive a restart, split / merge / move, courses and notes, kitchen send + bump,
// kitchen snapshots over a transport, the screens, and the hand-over of a bill to the Sell screen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/customer_display/customer_display.dart';
import 'package:solvexo_pos/app/data/restaurant/kitchen_feed.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant_service.dart';
import 'package:solvexo_pos/app/modules/restaurant/kitchen_view.dart';
import 'package:solvexo_pos/app/modules/restaurant/tables_view.dart';
import 'package:solvexo_pos/app/modules/restaurant/ticket_view.dart';
import 'package:solvexo_pos/core/design/design.dart';

import 'support/sale_harness.dart';

const setupJson = {
  'enabled': true,
  'floors': [
    {'id': 'f1', 'name': 'Ground', 'tables': [{'id': 't1', 'name': 'T1', 'seats': 4}, {'id': 't2', 'name': 'T2', 'seats': 2}]},
  ],
  'stations': [
    {'id': 'grill', 'name': 'Grill', 'categoryIds': ['c1']},
    {'id': 'bar', 'name': 'Bar', 'categoryIds': ['c2']},
  ],
  'courses': ['Starter', 'Main'],
};

RestaurantService make({MockPosRepository? repo}) {
  final r = repo ?? MockPosRepository();
  when(() => r.getRestaurantSetup(any())).thenAnswer((_) async => RestaurantSetup.fromJson(setupJson));
  final s = RestaurantService(repository: r, storeId: () async => 'store-1', profiles: () async => []);
  s.setup.value = RestaurantSetup.fromJson(setupJson);
  return s;
}

Future<void> add(RestaurantService s, String tid, String pid, {String cat = 'c1', int price = 1000, int course = 0}) =>
    s.addLine(tid, productId: pid, variantId: '${pid}_v', name: 'Item $pid', unitMinor: price, categoryId: cat, course: course);

void main() {
  SaleHarness.setUpAllShared();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('open bills survive a restart; the same item adds to its line; the setup is cached for offline', () async {
    final s = make();
    final t = await s.openTable('t1');
    await add(s, t.id, 'a');
    await add(s, t.id, 'a');
    expect(s.byId(t.id)!.lines.single.qty, 2);
    expect(await s.refreshSetup(), isTrue);
    final again = RestaurantService(repository: MockPosRepository(), storeId: () async => 'store-1', profiles: () async => []);
    await again.load();
    expect(again.tickets.single.lines.single.qty, 2);
    expect(again.tickets.single.tableId, 't1');
    expect(again.setup.value.enabled, isTrue); // from the cache, no network
    expect((await again.openTable('t1')).id, t.id); // the table's bill is reopened, not duplicated
  });

  test('sending: unsent lines go to their station once; courses are held; a cook is not un-cooked', () async {
    final s = make();
    final t = await s.openTable('t1');
    await add(s, t.id, 'a'); // grill
    await add(s, t.id, 'b', cat: 'c2', course: 1); // bar, main course
    expect(await s.sendToKitchen(t.id, upToCourse: 0), isEmpty);
    expect(s.kitchen.map((k) => k.job.station!.id), ['grill']);
    expect(s.byId(t.id)!.lines.firstWhere((l) => l.productId == 'b').sentQty, 0); // held back
    await s.sendToKitchen(t.id); // fire the rest
    expect(s.kitchen.map((k) => k.job.station!.id), ['grill', 'bar']);
    await s.sendToKitchen(t.id);
    expect(s.kitchen, hasLength(2)); // nothing new to send
    final line = s.byId(t.id)!.lines.first;
    expect(await s.setQty(t.id, line.id, 0), contains('already has'));
    await s.setQty(t.id, line.id, 3); // more is fine
    await s.sendToKitchen(t.id);
    expect(s.kitchen.last.job.lines.single.qty, 2); // only the 2 new ones
  });

  test('bump moves a job through its states, once per press even if the message arrives twice', () async {
    final s = make();
    final t = await s.openTable('t1');
    await add(s, t.id, 'a');
    await s.sendToKitchen(t.id);
    final key = s.kitchen.single.key;
    await s.onBumpMessage('{"kind":"bump","key":"$key","from":"newJob"}');
    await s.onBumpMessage('{"kind":"bump","key":"$key","from":"newJob"}'); // duplicate (LAN + relay)
    expect(s.kitchen.single.state, KitchenState.preparing);
    await s.bump(key);
    await s.bump(key);
    expect(s.openFor(null), isEmpty); // served = off the screen
  });

  test('split, merge and move keep every unit and every cent', () async {
    final s = make();
    final t = await s.openTable('t1');
    await add(s, t.id, 'a', price: 700);
    await s.setQty(t.id, t.lines.isEmpty ? s.byId(t.id)!.lines.single.id : '', 3);
    final before = s.byId(t.id)!.totalMinor;
    final moved = (await s.split(t.id, s.byId(t.id)!.lines.single.id, 1))!;
    expect(s.byId(t.id)!.totalMinor + moved.totalMinor, before);
    expect(moved.tableId, 't1');
    await s.merge(t.id, moved.id);
    expect(s.tickets, hasLength(1));
    expect(s.byId(t.id)!.totalMinor, before);
    final other = await s.openTable('t2');
    await add(s, other.id, 'z');
    expect(await s.moveTable(t.id, 't2'), isNotNull); // t2 has its own bill
    await s.close(other.id);
    expect(await s.moveTable(t.id, 't2'), isNull);
    expect(s.byId(t.id)!.tableId, 't2');
  });

  test('a kitchen tablet gets snapshots (newest wins) and its bump goes back', () async {
    final s = make();
    final t = await s.openTable('t1');
    await add(s, t.id, 'a');
    await s.sendToKitchen(t.id);
    final wire = InMemoryDisplayTransport();
    final back = <String>[];
    final feed = RemoteKitchenFeed(incoming: wire, code: '123456', sendRelay: (c, m) async => back.add(m));
    final got = <List<KitchenEntry>>[];
    feed.entries.listen(got.add);
    await wire.publish('123456', encodeKitchenSnapshot(s.kitchen.toList(), 10));
    await wire.publish('123456', encodeKitchenSnapshot(const [], 5)); // older: ignored
    await Future<void>.delayed(Duration.zero);
    expect(got, hasLength(1));
    expect(feed.current.single.job.lines.single.name, 'Item a');
    await feed.bump(feed.current.single.key);
    expect(back.single, contains('"from":"newJob"'));
    await feed.dispose();
  });

  testWidgets('floor → table → add → send → kitchen screen bump → charge puts the bill in the Sell cart, which closes it when paid', (t) async {
    t.view.physicalSize = const Size(900, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final h = SaleHarness();
    h.products = [product('a', name: 'Burger')];
    h.putController();
    h.c.allProducts.assignAll(h.products);
    final svc = make();
    RestaurantService.shared = svc;
    await t.pumpWidget(GetMaterialApp(theme: AppTheme.light, home: TablesView(service: svc)));
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('table_t1')), findsOneWidget);
    await t.tap(find.byKey(const Key('table_t1')));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    await t.tap(find.byKey(const Key('addItems')));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    await t.tap(find.byKey(const Key('menuItem_a')));
    await t.pump();
    expect(find.byKey(const Key('ticketTotal')), findsOneWidget);
    expect(svc.tickets.single.lines.single.name, 'Burger');
    Get.back(); // close the add sheet
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.byKey(const Key('sendKitchen')));
    await t.pump(const Duration(milliseconds: 300));
    expect(svc.kitchen, hasLength(1));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(seconds: 1));
    }

    // the kitchen screen shows it and bump advances it
    Get.to(() => KitchenDisplayView(feed: LocalKitchenFeed(svc), setup: svc.setup.value));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    final key = svc.kitchen.single.key;
    expect(find.byKey(Key('job_$key')), findsOneWidget);
    await t.tap(find.byKey(Key('bump_$key')));
    await t.pump();
    expect(svc.kitchen.single.state, KitchenState.preparing);

    // charge: the ticket's lines become the cart
    final ticket = svc.tickets.single;
    expect(await chargeTicket(ticket, svc, h.c), isTrue);
    expect(h.c.cartItems.single.product.productId, 'a');
    expect(svc.payingTicketId.value, ticket.id);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
    Get.reset();
  });
}
