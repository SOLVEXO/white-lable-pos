/// L6 — the smart home grid: custom tiles per store (and per register), edited by managers, cached on the till.
/// Pure model + resolver; the server never changes the grid by itself (suggestions are only shown for a manager to accept).
library;

enum HomeTileType { product, category, action }

class HomeTile {
  const HomeTile({required this.id, required this.type, required this.refId, this.label, this.color});
  final String id, refId;
  final HomeTileType type;
  final String? label, color;

  factory HomeTile.fromJson(Map<String, dynamic> j) => HomeTile(
        id: '${j['id']}',
        type: HomeTileType.values.firstWhere((t) => t.name == j['type'], orElse: () => HomeTileType.product),
        refId: '${j['refId']}',
        label: j['label'] as String?,
        color: j['color'] as String?,
      );

  Map<String, dynamic> toJson() => {'id': id, 'type': type.name, 'refId': refId, 'label': label, 'color': color};
}

class HomeGrid {
  const HomeGrid({this.tiles = const [], this.registers = const {}, this.updatedAt});
  final List<HomeTile> tiles;
  final Map<String, List<HomeTile>> registers;
  final String? updatedAt;

  static const empty = HomeGrid();

  factory HomeGrid.fromJson(Map<String, dynamic> j) => HomeGrid(
        tiles: [for (final x in (j['tiles'] as List? ?? const [])) if (x is Map) HomeTile.fromJson(x.cast<String, dynamic>())],
        registers: {
          for (final e in ((j['registers'] as Map?) ?? const {}).entries)
            '${e.key}': [for (final x in (e.value as List? ?? const [])) if (x is Map) HomeTile.fromJson(x.cast<String, dynamic>())],
        },
        updatedAt: j['updatedAt'] as String?,
      );

  Map<String, dynamic> toJson() => {'tiles': [for (final t in tiles) t.toJson()], 'registers': {for (final e in registers.entries) e.key: [for (final t in e.value) t.toJson()]}};

  /// The tiles this till shows: its own register's list when the manager made one, else the store's. Tiles whose product/category no longer
  /// exists on this till are left out (a deleted product never shows a dead tile); actions are always kept.
  List<HomeTile> forRegister(String? registerId, {required bool Function(HomeTile) exists}) {
    final own = registerId == null ? null : registers[registerId];
    return [for (final t in (own != null && own.isNotEmpty ? own : tiles)) if (t.type == HomeTileType.action || exists(t)) t];
  }

  /// Pin / unpin helpers for the editor (they return a new grid; the caller saves it).
  HomeGrid pin(HomeTile t, {String? registerId}) {
    if (registerId == null) return HomeGrid(tiles: [...tiles.where((x) => !(x.type == t.type && x.refId == t.refId)), t], registers: registers);
    final cur = registers[registerId] ?? const <HomeTile>[];
    return HomeGrid(tiles: tiles, registers: {...registers, registerId: [...cur.where((x) => !(x.type == t.type && x.refId == t.refId)), t]});
  }

  HomeGrid unpin(String tileId, {String? registerId}) => registerId == null
      ? HomeGrid(tiles: [for (final t in tiles) if (t.id != tileId) t], registers: registers)
      : HomeGrid(tiles: tiles, registers: {...registers, registerId: [for (final t in registers[registerId] ?? const <HomeTile>[]) if (t.id != tileId) t]});

  HomeGrid move(int from, int to, {String? registerId}) {
    final list = [...(registerId == null ? tiles : (registers[registerId] ?? const <HomeTile>[]))];
    if (from < 0 || from >= list.length) return this;
    final t = list.removeAt(from);
    list.insert(to.clamp(0, list.length), t);
    return registerId == null ? HomeGrid(tiles: list, registers: registers) : HomeGrid(tiles: tiles, registers: {...registers, registerId: list});
  }
}
