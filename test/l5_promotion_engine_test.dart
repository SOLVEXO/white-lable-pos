import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/promotions/promotion_engine.dart';

PromoLine line(String id, int unit, int qty, {String? cat}) => PromoLine(id: id, productId: 'p$id', categoryId: cat, unitMinor: unit, qty: qty);
Promotion promo(Map<String, dynamic> j) => Promotion.fromJson({'id': 'x', 'name': 'X', ...j});
final e = PromotionEngine();
final wed = DateTime(2026, 12, 23, 18, 30); // a Wednesday

void main() {
  fixtureTests();
  test('percentage on a category only touches that category', () {
    final r = e.apply(lines: [line('a', 1000, 2, cat: 'c1'), line('b', 500, 1, cat: 'c2')], promotions: [promo({'kind': 'percentage', 'value': 10, 'target': 'category', 'categoryIds': ['c1']})], now: wed);
    expect(r.totalMinor, 200);
    expect(r.lineMinor('a'), 200);
    expect(r.lineMinor('b'), 0);
  });

  test('buy 2 get 1 free: cheapest of every group of three, twice for six units', () {
    final p = promo({'kind': 'bogo', 'buyQuantity': 2, 'getQuantity': 1, 'getDiscountPercent': 100});
    expect(e.apply(lines: [line('a', 300, 3)], promotions: [p], now: wed).totalMinor, 300);
    expect(e.apply(lines: [line('a', 300, 5)], promotions: [p], now: wed).totalMinor, 300);
    expect(e.apply(lines: [line('a', 300, 6)], promotions: [p], now: wed).totalMinor, 600);
    expect(e.apply(lines: [line('a', 300, 2)], promotions: [p], now: wed).totalMinor, 0);
    // mixed prices: the cheapest unit of the three is the free one
    expect(e.apply(lines: [line('a', 500, 2), line('b', 100, 1)], promotions: [p], now: wed).lineMinor('b'), 100);
  });

  test('quantity tiers pick the best reached tier', () {
    final p = promo({'kind': 'quantity_tier', 'tiers': [{'minQty': 3, 'percent': 10}, {'minQty': 6, 'percent': 15}]});
    expect(e.apply(lines: [line('a', 1000, 2)], promotions: [p], now: wed).totalMinor, 0);
    expect(e.apply(lines: [line('a', 1000, 3)], promotions: [p], now: wed).totalMinor, 300);
    expect(e.apply(lines: [line('a', 1000, 4), line('b', 1000, 2)], promotions: [p], now: wed).totalMinor, 900);
  });

  test('bundle price: every full bundle costs the bundle price; the split adds up exactly', () {
    final p = promo({'kind': 'bundle_price', 'bundleQty': 3, 'bundlePrice': 25});
    final r = e.apply(lines: [line('a', 1000, 2), line('b', 1000, 1), line('c', 1000, 2)], promotions: [p], now: wed);
    expect(r.totalMinor, 500);
    expect(r.lineMinor('a') + r.lineMinor('b') + r.lineMinor('c'), 500);
  });

  test('time window: day + hours, wrapping midnight, outside = nothing', () {
    final happy = promo({'kind': 'time_window', 'baseType': 'percentage', 'value': 20, 'days': [1, 2, 3, 4, 5], 'fromTime': '17:00', 'toTime': '21:00'});
    expect(e.apply(lines: [line('a', 1000, 1)], promotions: [happy], now: wed).totalMinor, 200);
    expect(e.apply(lines: [line('a', 1000, 1)], promotions: [happy], now: DateTime(2026, 12, 23, 12)).totalMinor, 0);
    expect(e.apply(lines: [line('a', 1000, 1)], promotions: [happy], now: DateTime(2026, 12, 27, 18)).totalMinor, 0); // Sunday
    final night = promo({'kind': 'time_window', 'value': 10, 'days': [5], 'fromTime': '22:00', 'toTime': '02:00'});
    expect(e.apply(lines: [line('a', 1000, 1)], promotions: [night], now: DateTime(2026, 12, 26, 1)).totalMinor, 100); // Sat 01:00 = Fri's window
    expect(e.apply(lines: [line('a', 1000, 1)], promotions: [night], now: DateTime(2026, 12, 25, 23)).totalMinor, 100);
  });

  test('min order, date window and segment gate a promotion', () {
    final p = promo({'kind': 'percentage', 'value': 10, 'minOrderAmount': 50, 'customerSegmentId': 'vip', 'endsAt': '2026-12-24T00:00:00.000'});
    final l = [line('a', 6000, 1)];
    expect(e.apply(lines: l, promotions: [p], now: wed).totalMinor, 0); // not in the segment
    expect(e.apply(lines: l, promotions: [p], now: wed, segmentIds: {'vip'}).totalMinor, 600);
    expect(e.apply(lines: [line('a', 4000, 1)], promotions: [p], now: wed, segmentIds: {'vip'}).totalMinor, 0); // under the minimum
    expect(e.apply(lines: l, promotions: [p], now: DateTime(2026, 12, 25), segmentIds: {'vip'}).totalMinor, 0); // ended
  });

  test('stacking: non-exclusive promotions add up but never push a line below zero', () {
    final a = promo({'id': 'a', 'kind': 'percentage', 'value': 70});
    final b = promo({'id': 'b', 'kind': 'percentage', 'value': 70});
    final r = e.apply(lines: [line('a', 1000, 1)], promotions: [a, b], now: wed);
    expect(r.totalMinor, 1000);
    expect(r.applied.length, 2);
    expect(r.blocksCoupon, false);
  });

  test('exclusive promotion wins alone only when it saves more, and then blocks a coupon', () {
    final ex = promo({'id': 'ex', 'kind': 'percentage', 'value': 30, 'exclusive': true});
    final small = promo({'id': 's', 'kind': 'percentage', 'value': 5});
    final r = e.apply(lines: [line('a', 1000, 1)], promotions: [ex, small], now: wed);
    expect(r.applied.single.promotionId, 'ex');
    expect(r.blocksCoupon, true);
    final big = promo({'id': 'b', 'kind': 'percentage', 'value': 40});
    final r2 = e.apply(lines: [line('a', 1000, 1)], promotions: [ex, big], now: wed);
    expect(r2.applied.single.promotionId, 'b');
    expect(r2.blocksCoupon, false);
  });

  test('guard: below cost or above the maximum needs a manager', () {
    final lines = [line('a', 1000, 1)];
    final r = e.apply(lines: lines, promotions: [promo({'kind': 'percentage', 'value': 40})], now: wed);
    expect(const PromotionGuard().needsManager(lines: lines, result: r), false);
    expect(const PromotionGuard(maxDiscountPercent: 30).needsManager(lines: lines, result: r), true);
    expect(const PromotionGuard().needsManager(lines: lines, result: r, costMinorByLine: {'a': 700}), true);
    expect(const PromotionGuard().needsManager(lines: lines, result: r, costMinorByLine: {'a': 500}), false);
  });

  test('fixed amount is capped at the subtotal and shaped from the server json', () {
    final p = promo({'kind': 'fixed', 'baseType': 'fixed', 'value': 50});
    expect(e.apply(lines: [line('a', 3000, 1)], promotions: [p], now: wed).totalMinor, 3000);
    expect(e.apply(lines: [line('a', 10000, 1)], promotions: [p], now: wed).totalMinor, 5000);
  });
}

// ── shared fixtures: the SAME cases are replayed against the server's TypeScript copy (solvexo-api/src/pos/pos-promotion-engine.spec.ts)
void fixtureTests() {
  final raw = jsonDecode(File('test/fixtures/promotions_cases.json').readAsStringSync()) as Map<String, dynamic>;
  group('shared promotion fixtures', () {
    for (final c in (raw['cases'] as List).cast<Map<String, dynamic>>()) {
      test(c['name'] as String, () {
        final lines = [for (final l in (c['lines'] as List).cast<Map<String, dynamic>>()) PromoLine(id: l['id'], productId: l['productId'], categoryId: l['categoryId'], unitMinor: l['unitMinor'], qty: l['qty'])];
        final promos = [for (final p in (c['promotions'] as List).cast<Map<String, dynamic>>()) Promotion.fromJson(p)];
        final r = PromotionEngine().apply(lines: lines, promotions: promos, now: DateTime.parse((c['at'] as Map)['date'] as String));
        expect(r.totalMinor, c['expectTotal']);
        final per = c['expectPerLine'] as Map?;
        if (per != null) per.forEach((k, v) => expect(r.lineMinor('$k'), v, reason: 'line $k'));
        if (c['expectBlocksCoupon'] != null) expect(r.blocksCoupon, c['expectBlocksCoupon']);
      });
    }
  });
}
