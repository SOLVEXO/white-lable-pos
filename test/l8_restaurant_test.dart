import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant.dart';

TicketLine line(String id, String name, int unit, int qty, {String? cat, int course = 0, int sent = 0, String? note}) => TicketLine(id: id, name: name, unitMinor: unit, qty: qty, categoryId: cat, course: course, sentQty: sent, note: note);
Ticket ticket(List<TicketLine> l, {String id = 'T1'}) => Ticket(id: id, kind: OrderKind.dineIn, tableId: 'tb1', lines: l);

final setup = RestaurantSetup.fromJson({
  'enabled': true,
  'floors': [{'id': 'f1', 'name': 'Ground', 'tables': [{'id': 'tb1', 'name': 'T1', 'seats': 4}]}],
  'stations': [{'id': 'k', 'name': 'Kitchen', 'categoryIds': ['food']}, {'id': 'b', 'name': 'Bar', 'categoryIds': ['drinks']}],
});

void main() {
  test('setup parses and routes categories to stations', () {
    expect(setup.enabled, true);
    expect(setup.floors.single.tables.single.name, 'T1');
    expect(setup.stationFor('drinks')!.name, 'Bar');
    expect(setup.stationFor('retail'), isNull);
    expect(RestaurantSetup.off.enabled, false);
  });

  test('split a line: units and money are conserved, unsent units move first', () {
    final t = ticket([line('a', 'Burger', 500, 4, sent: 3), line('b', 'Cola', 100, 1)]);
    final r = TicketOps.splitLine(t, 'a', 3, newId: 'T2');
    expect(r.from.totalMinor + r.to.totalMinor, t.totalMinor);
    expect(r.to.lines.single.qty, 3);
    expect(r.to.lines.single.sentQty, 2); // 1 unsent unit stayed behind... 4 qty, 3 sent: moving 3 → the 1 unsent stays, so 2 sent move
    expect(r.from.lines.first.qty, 1);
    expect(r.from.lines.first.sentQty, 1);
    expect(r.to.tableId, 'tb1');
    final whole = TicketOps.splitLine(t, 'b', 1, newId: 'T3');
    expect(whole.from.lines.map((l) => l.id), ['a']);
    expect(() => TicketOps.splitLine(t, 'a', 5, newId: 'x'), throwsArgumentError);
  });

  test('split evenly gives the remainder to the first parts', () {
    expect(TicketOps.splitEvenly(1000, 3), [334, 333, 333]);
    expect(TicketOps.splitEvenly(1000, 3).fold<int>(0, (s, v) => s + v), 1000);
    expect(() => TicketOps.splitEvenly(10, 0), throwsArgumentError);
  });

  test('merge combines identical lines and sums guests', () {
    final a = Ticket(id: 'A', kind: OrderKind.dineIn, tableId: 'tb1', guests: 2, lines: [line('1', 'Tea', 100, 2, sent: 2)]);
    final b = Ticket(id: 'B', kind: OrderKind.dineIn, tableId: 'tb2', guests: 3, lines: [line('2', 'Tea', 100, 1), line('3', 'Soup', 300, 1)]);
    final m = TicketOps.merge(a, b);
    expect(m.id, 'A');
    expect(m.tableId, 'tb1');
    expect(m.guests, 5);
    expect(m.lines.length, 2);
    expect(m.lines.first.qty, 3);
    expect(m.totalMinor, a.totalMinor + b.totalMinor);
  });

  test('kitchen send: routed by station, only unsent units, marked sent, held courses stay', () {
    final t = ticket([
      line('1', 'Burger', 500, 2, cat: 'food', course: 1, note: 'no onion'),
      line('2', 'Cola', 100, 2, cat: 'drinks', sent: 1),
      line('3', 'Cake', 400, 1, cat: 'food', course: 2),
      line('4', 'T-shirt', 900, 1, cat: 'retail'),
    ]);
    final r = KitchenRouter(setup).send(t, upToCourse: 1);
    final byStation = {for (final j in r.jobs) j.station?.id: j};
    expect(byStation['k']!.lines.single.name, 'Burger');
    expect(byStation['b']!.lines.single.qty, 1); // only the unsent cola
    expect(byStation[null]!.lines.single.name, 'T-shirt'); // never lost
    expect(r.ticket.lines.firstWhere((l) => l.id == '3').sentQty, 0); // dessert held back
    expect(r.ticket.lines.firstWhere((l) => l.id == '1').unsentQty, 0);
    // sending again with nothing new produces nothing; firing the dessert later sends only it
    expect(KitchenRouter(setup).send(r.ticket, upToCourse: 1).jobs, isEmpty);
    expect(KitchenRouter(setup).send(r.ticket).jobs.single.lines.single.name, 'Cake');
  });

  test('kitchen queue: oldest first, bump walks the states, served drops off', () {
    final q = KitchenQueue();
    final j1 = KitchenJob(station: setup.stations.first, ticketId: 'A', tableId: 't', kind: OrderKind.dineIn, lines: const []);
    final j2 = KitchenJob(station: setup.stations.first, ticketId: 'B', tableId: 't', kind: OrderKind.takeaway, lines: const []);
    q.add(j2, DateTime(2026, 1, 1, 12, 5));
    q.add(j1, DateTime(2026, 1, 1, 12, 0));
    expect(q.open.map((e) => e.job.ticketId), ['A', 'B']);
    expect(q.bump('A', 'k'), KitchenState.preparing);
    expect(q.bump('A', 'k'), KitchenState.ready);
    expect(q.bump('A', 'k'), KitchenState.served);
    expect(q.open.map((e) => e.job.ticketId), ['B']);
    expect(q.bump('zzz', 'k'), isNull);
  });
}
