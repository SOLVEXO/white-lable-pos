import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/home_grid/home_grid.dart';

HomeTile t(String id, HomeTileType type, String ref) => HomeTile(id: id, type: type, refId: ref);

void main() {
  test('json round trip keeps store and register tiles', () {
    final g = HomeGrid(tiles: [t('a', HomeTileType.product, 'p1')], registers: {'r1': [t('b', HomeTileType.action, 'hold')]});
    final back = HomeGrid.fromJson(g.toJson());
    expect(back.tiles.single.refId, 'p1');
    expect(back.registers['r1']!.single.type, HomeTileType.action);
  });

  test('a register with its own list uses it, otherwise the store list; dead tiles drop, actions stay', () {
    final g = HomeGrid(
      tiles: [t('a', HomeTileType.product, 'p1'), t('c', HomeTileType.product, 'gone'), t('d', HomeTileType.action, 'hold')],
      registers: {'r1': [t('b', HomeTileType.category, 'c1')]},
    );
    bool exists(HomeTile x) => x.refId != 'gone';
    expect(g.forRegister('r1', exists: exists).map((x) => x.id), ['b']);
    expect(g.forRegister('r2', exists: exists).map((x) => x.id), ['a', 'd']);
    expect(g.forRegister(null, exists: exists).length, 2);
    expect(HomeGrid.empty.forRegister('r1', exists: exists), isEmpty);
  });

  test('pin does not duplicate, unpin and move edit the right list', () {
    var g = HomeGrid.empty.pin(t('a', HomeTileType.product, 'p1')).pin(t('a2', HomeTileType.product, 'p1')).pin(t('b', HomeTileType.product, 'p2'));
    expect(g.tiles.map((x) => x.id), ['a2', 'b']);
    g = g.move(1, 0);
    expect(g.tiles.map((x) => x.id), ['b', 'a2']);
    g = g.pin(t('r', HomeTileType.category, 'c'), registerId: 'r1');
    expect(g.tiles.length, 2);
    expect(g.registers['r1']!.single.id, 'r');
    g = g.unpin('b').unpin('r', registerId: 'r1');
    expect(g.tiles.map((x) => x.id), ['a2']);
    expect(g.registers['r1'], isEmpty);
  });
}
