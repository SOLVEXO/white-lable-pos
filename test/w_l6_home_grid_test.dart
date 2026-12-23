// L6 (UI wiring) — the home grid on the Sell screen: tiles from the cache (offline), tap adds / filters, manager edit + save, suggestions.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/home_grid/home_grid.dart';
import 'package:solvexo_pos/app/data/home_grid/home_grid_cache.dart';

import 'support/sale_harness.dart';

HomeGridCache cacheWith(MockPosRepository repo) => HomeGridCache(repository: repo, storeId: () async => 'store-1');

void main() {
  SaleHarness.setUpAllShared();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    registerFallbackValue(HomeGrid.empty);
  });

  test('the cache keeps the grid on the till: a read is stored, a fresh cache loads it with no network', () async {
    final repo = MockPosRepository();
    when(() => repo.getHomeGrid('store-1')).thenAnswer((_) async => const HomeGrid(tiles: [HomeTile(id: 't1', type: HomeTileType.product, refId: 'a')]));
    expect(await cacheWith(repo).refresh(), isTrue);
    final offline = cacheWith(MockPosRepository());
    await offline.loadLocal();
    expect(offline.grid.value.tiles.single.refId, 'a');
  });

  test('a failed save keeps the old grid; a good save replaces it', () async {
    final repo = MockPosRepository();
    final cache = cacheWith(repo);
    when(() => repo.putHomeGrid('store-1', any())).thenAnswer((_) async => (success: false, message: 'offline'));
    const next = HomeGrid(tiles: [HomeTile(id: 'x', type: HomeTileType.action, refId: 'hold')]);
    expect(await cache.save(next), 'offline');
    expect(cache.grid.value.tiles, isEmpty);
    when(() => repo.putHomeGrid('store-1', any())).thenAnswer((_) async => (success: true, message: null));
    expect(await cache.save(next), isNull);
    expect(cache.grid.value.tiles.single.id, 'x');
  });

  testWidgets('tiles show on the sell screen; a product tile adds, a dead tile is hidden, a manager can edit and save', (t) async {
    final repo = MockPosRepository();
    final cache = cacheWith(repo);
    HomeGridCache.shared = cache;
    cache.grid.value = const HomeGrid(tiles: [
      HomeTile(id: 'p1', type: HomeTileType.product, refId: 'a'),
      HomeTile(id: 'gone', type: HomeTileType.product, refId: 'deleted'),
      HomeTile(id: 'act', type: HomeTileType.action, refId: 'custom_item'),
    ]);
    final h = SaleHarness();
    await h.mount(t, manager: true);
    expect(find.byKey(const Key('homeTile_p1')), findsOneWidget);
    expect(find.byKey(const Key('homeTile_gone')), findsNothing);
    expect(find.byKey(const Key('homeTile_act')), findsOneWidget);
    await t.tap(find.byKey(const Key('homeTile_p1')));
    await h.settle(t);
    expect(h.c.cartItems.single.product.productId, 'a');

    when(() => repo.putHomeGrid('store-1', any())).thenAnswer((_) async => (success: true, message: null));
    when(() => repo.homeGridSuggestions('store-1')).thenAnswer((_) async => [const HomeTile(id: 's-b', type: HomeTileType.product, refId: 'b', label: 'Best B')]);
    await t.ensureVisible(find.byKey(const Key('homeGridEdit')));
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.byKey(const Key('homeGridEdit')));
    await h.settle(t);
    expect(find.byKey(const Key('editTile_act'), skipOffstage: false), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('removeTile_act')));
    await t.tap(find.byKey(const Key('removeTile_act')));
    await t.pump();
    await t.ensureVisible(find.byKey(const Key('addAction_hold')));
    await t.tap(find.byKey(const Key('addAction_hold')));
    await t.ensureVisible(find.byKey(const Key('showSuggestions')));
    await t.tap(find.byKey(const Key('showSuggestions')));
    await h.settle(t);
    await t.ensureVisible(find.byKey(const Key('suggest_b')));
    await t.tap(find.byKey(const Key('suggest_b')));
    await t.ensureVisible(find.byKey(const Key('saveHomeGrid')));
    await t.tap(find.byKey(const Key('saveHomeGrid')));
    await h.settle(t);
    final ids = cache.grid.value.tiles.map((e) => e.refId).toList();
    expect(ids, containsAll(['a', 'hold', 'b']));
    expect(ids, isNot(contains('custom_item')));
  });

  testWidgets('a cashier (not a manager) sees tiles but no edit button', (t) async {
    final cache = cacheWith(MockPosRepository());
    HomeGridCache.shared = cache;
    cache.grid.value = const HomeGrid(tiles: [HomeTile(id: 'act', type: HomeTileType.action, refId: 'scan')]);
    await SaleHarness().mount(t);
    expect(find.byKey(const Key('homeTile_act')), findsOneWidget);
    expect(find.byKey(const Key('homeGridEdit')), findsNothing);
  });
}
