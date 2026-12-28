/// L11 — the server's insights, parsed defensively (missing lists = empty; cost fields may be absent when the owner hides costs).
class ReorderSuggestion {
  const ReorderSuggestion({required this.variantId, required this.productId, required this.name, required this.stock, required this.suggestedQty, this.unit, this.daysOfCover, this.estimatedCostMinor, this.unitCostMinor});
  final String variantId, productId, name;

  /// 'kg' for a weighed item (then [stock] and [suggestedQty] are decimal kg)
  final String? unit;
  final num stock, suggestedQty;
  final double? daysOfCover;
  final int? estimatedCostMinor, unitCostMinor;
  factory ReorderSuggestion.fromJson(Map<String, dynamic> j) => ReorderSuggestion(
        variantId: '${j['variantId']}', productId: '${j['productId']}', name: '${j['name'] ?? j['sku'] ?? ''}',
        stock: (j['stock'] as num?) ?? 0, suggestedQty: (j['suggestedQty'] as num?) ?? 0, unit: j['unit'] as String?,
        daysOfCover: (j['daysOfCover'] as num?)?.toDouble(), estimatedCostMinor: (j['estimatedCostMinor'] as num?)?.toInt(), unitCostMinor: (j['unitCostMinor'] as num?)?.toInt(),
      );
}

class StockNote {
  const StockNote({required this.name, required this.variantId, this.qty = 0, this.unit, this.detail});
  final String name, variantId;

  /// Whole units, or decimal kg when [unit] is 'kg'
  final num qty;
  final String? unit;
  final String? detail;
}

class Insights {
  const Insights({this.days = 30, this.bestSellers = const [], this.reorder = const [], this.slowMovers = const [], this.deadStock = const [], this.marginAlerts = const [], this.costsHidden = false, this.leadDays = 7, this.itemsConsidered, this.withReorderPoint});
  final int days;
  final List<StockNote> bestSellers, slowMovers, deadStock, marginAlerts;
  final List<ReorderSuggestion> reorder;
  final bool costsHidden;

  /// FIX-10: why the reorder list may be empty — the cover threshold (days) and how many items could have qualified. Null on an older server.
  final int leadDays;
  final int? itemsConsidered, withReorderPoint;

  bool get isEmpty => bestSellers.isEmpty && reorder.isEmpty && slowMovers.isEmpty && deadStock.isEmpty && marginAlerts.isEmpty;

  /// Draft purchase-order lines from the suggestions (one per variant, quantity as suggested); the manager reviews before anything is ordered.
  List<({String variantId, num qty})> draftPoLines() => [for (final r in reorder) if (r.suggestedQty > 0) (variantId: r.variantId, qty: r.suggestedQty)];

  factory Insights.fromJson(Map<String, dynamic> j) {
    List<Map<String, dynamic>> list(String k) => [for (final x in (j[k] as List? ?? const [])) if (x is Map) x.cast<String, dynamic>()];
    StockNote note(Map<String, dynamic> x, String? detail) => StockNote(name: '${x['name'] ?? ''}', variantId: '${x['variantId']}', qty: (x['qty'] as num?) ?? (x['stock'] as num?) ?? 0, unit: x['unit'] as String?, detail: detail);
    return Insights(
      days: (j['days'] as num?)?.toInt() ?? 30,
      bestSellers: [for (final x in list('bestSellers')) note(x, null)],
      reorder: [for (final x in list('reorder')) ReorderSuggestion.fromJson(x)],
      slowMovers: [for (final x in list('slowMovers')) note(x, '${x['daysOfCover']} days of stock')],
      deadStock: [for (final x in list('deadStock')) note(x, 'no sales')],
      marginAlerts: [for (final x in list('marginAlerts')) note(x, x['belowCost'] == true ? 'sold below cost' : '${x['marginPercent']}% margin')],
      costsHidden: j['costsHidden'] == true,
      leadDays: ((j['reorderInfo'] as Map?)?['leadDays'] as num?)?.toInt() ?? 7,
      itemsConsidered: ((j['reorderInfo'] as Map?)?['considered'] as num?)?.toInt(),
      withReorderPoint: ((j['reorderInfo'] as Map?)?['withReorderPoint'] as num?)?.toInt(),
    );
  }
}
