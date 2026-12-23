/// L5 — automatic promotions, applied on the till from the cached list (GET /api/pos/sync/:storeId/promotions). Pure Dart, integer minor units,
/// no I/O: the same fixtures (`test/fixtures/promotions_cases.json`) are meant to be replayed against the server's check.
///
/// Rules (decided in PARITY_PLAN §6):
///  * a promotion applies to the lines its `target` selects (store / category / products), inside its date window, its day+time window
///    (`days` 0 = Sunday, `fromTime`/`toTime` "HH:mm", wraps midnight), for its customer segment, and above `minOrderAmount`;
///  * non-exclusive promotions stack with each other and with a coupon; an exclusive one stands alone when it saves more than the stack,
///    and then no coupon may be added ([PromoResult.blocksCoupon]);
///  * a line can never be discounted below zero (later promotions are capped by what is left of the line);
///  * below-cost / over-max-discount results need a manager ([PromotionGuard]).
library;

class PromoLine {
  const PromoLine({required this.id, required this.productId, this.categoryId, required this.unitMinor, required this.qty});
  final String id;
  final String productId;
  final String? categoryId;
  final int unitMinor;
  final int qty;
  int get totalMinor => unitMinor * qty;
}

class Promotion {
  const Promotion({
    required this.id,
    required this.name,
    required this.kind,
    this.baseType = 'percentage',
    this.value = 0,
    this.buyQuantity,
    this.getQuantity,
    this.getDiscountPercent = 100,
    this.target = 'store',
    this.categoryIds = const [],
    this.productIds = const [],
    this.minOrderMinor,
    this.startsAt,
    this.endsAt,
    this.segmentId,
    this.tiers = const [],
    this.bundleQty,
    this.bundlePriceMinor,
    this.days = const [],
    this.fromTime,
    this.toTime,
    this.exclusive = false,
  });

  /// percentage | fixed | bogo | quantity_tier | bundle_price | time_window
  final String id, name, kind, baseType, target;
  final double value;
  final int? buyQuantity, getQuantity, bundleQty, minOrderMinor, bundlePriceMinor;
  final double getDiscountPercent;
  final List<String> categoryIds, productIds;
  final DateTime? startsAt, endsAt;
  final String? segmentId;
  final List<({int minQty, double percent})> tiers;
  final List<int> days;
  final String? fromTime, toTime;
  final bool exclusive;

  /// [exp] = the store currency's decimal places (money on the wire is a decimal number).
  factory Promotion.fromJson(Map<String, dynamic> j, {int exp = 2}) {
    int? minor(dynamic v) => v is num ? (v * _pow10(exp)).round() : null;
    DateTime? dt(dynamic v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
    final kind = '${j['kind'] ?? 'percentage'}';
    return Promotion(
      id: '${j['id']}',
      name: '${j['name'] ?? 'Promotion'}',
      kind: kind,
      baseType: '${j['baseType'] ?? 'percentage'}',
      value: (j['value'] as num?)?.toDouble() ?? 0,
      buyQuantity: (j['buyQuantity'] as num?)?.toInt(),
      getQuantity: (j['getQuantity'] as num?)?.toInt(),
      getDiscountPercent: (j['getDiscountPercent'] as num?)?.toDouble() ?? 100,
      target: '${j['target'] ?? 'store'}',
      categoryIds: [for (final x in (j['categoryIds'] as List? ?? const [])) '$x'],
      productIds: [for (final x in (j['productIds'] as List? ?? const [])) '$x'],
      // for a fixed-amount discount `value` itself is money, so it is converted where it is used
      minOrderMinor: minor(j['minOrderAmount']),
      startsAt: dt(j['startsAt']),
      endsAt: dt(j['endsAt']),
      segmentId: j['customerSegmentId'] as String?,
      tiers: [for (final t in (j['tiers'] as List? ?? const [])) if (t is Map) (minQty: (t['minQty'] as num).toInt(), percent: (t['percent'] as num).toDouble())],
      bundleQty: (j['bundleQty'] as num?)?.toInt(),
      bundlePriceMinor: minor(j['bundlePrice']),
      days: [for (final d in (j['days'] as List? ?? const [])) (d as num).toInt()],
      fromTime: j['fromTime'] as String?,
      toTime: j['toTime'] as String?,
      exclusive: j['exclusive'] == true,
    );
  }
}

int _pow10(int e) => e <= 0 ? 1 : 10 * _pow10(e - 1);

class PromoApplied {
  const PromoApplied({required this.promotionId, required this.name, required this.amountMinor, required this.perLine});
  final String promotionId, name;
  final int amountMinor;

  /// lineId → minor units taken off that line (adds up to [amountMinor] exactly)
  final Map<String, int> perLine;
}

class PromoResult {
  const PromoResult(this.applied, {this.blocksCoupon = false});
  final List<PromoApplied> applied;
  final bool blocksCoupon;
  int get totalMinor => applied.fold(0, (s, a) => s + a.amountMinor);
  int lineMinor(String lineId) => applied.fold(0, (s, a) => s + (a.perLine[lineId] ?? 0));
  static const none = PromoResult([]);
}

class PromotionEngine {
  PromotionEngine({this.exp = 2});
  final int exp;

  PromoResult apply({
    required List<PromoLine> lines,
    required List<Promotion> promotions,
    required DateTime now,
    Set<String> segmentIds = const {},
  }) {
    final live = lines.where((l) => l.qty > 0 && l.unitMinor > 0).toList();
    if (live.isEmpty) return PromoResult.none;
    final subtotal = live.fold<int>(0, (s, l) => s + l.totalMinor);
    final cands = <({Promotion p, Map<String, int> per, int amount})>[];
    for (final p in promotions) {
      if (!_eligible(p, now, segmentIds, subtotal)) continue;
      final target = live.where((l) => _targets(p, l)).toList();
      if (target.isEmpty) continue;
      final per = _compute(p, target);
      final amount = per.values.fold<int>(0, (s, v) => s + v);
      if (amount > 0) cands.add((p: p, per: per, amount: amount));
    }
    if (cands.isEmpty) return PromoResult.none;

    final stack = cands.where((c) => !c.p.exclusive).toList()..sort((a, b) => b.amount.compareTo(a.amount));
    final room = {for (final l in live) l.id: l.totalMinor};
    final applied = <PromoApplied>[];
    int stackTotal = 0;
    for (final c in stack) {
      final capped = _cap(c.per, room);
      final sum = capped.values.fold<int>(0, (s, v) => s + v);
      if (sum <= 0) continue;
      applied.add(PromoApplied(promotionId: c.p.id, name: c.p.name, amountMinor: sum, perLine: capped));
      stackTotal += sum;
    }
    final ex = cands.where((c) => c.p.exclusive).toList()..sort((a, b) => b.amount.compareTo(a.amount));
    if (ex.isNotEmpty && ex.first.amount > stackTotal) {
      final c = ex.first;
      return PromoResult([PromoApplied(promotionId: c.p.id, name: c.p.name, amountMinor: c.amount, perLine: c.per)], blocksCoupon: true);
    }
    return PromoResult(applied);
  }

  Map<String, int> _cap(Map<String, int> per, Map<String, int> room) {
    final out = <String, int>{};
    per.forEach((id, v) {
      final take = v.clamp(0, room[id] ?? 0);
      if (take > 0) {
        out[id] = take;
        room[id] = (room[id] ?? 0) - take;
      }
    });
    return out;
  }

  bool _eligible(Promotion p, DateTime now, Set<String> segments, int subtotal) {
    if (p.startsAt != null && now.isBefore(p.startsAt!)) return false;
    if (p.endsAt != null && now.isAfter(p.endsAt!)) return false;
    if (p.segmentId != null && !segments.contains(p.segmentId)) return false;
    if (p.minOrderMinor != null && subtotal < p.minOrderMinor!) return false;
    final windowed = p.kind == 'time_window' || p.days.isNotEmpty || (p.fromTime != null && p.toTime != null);
    if (windowed && !_inWindow(p, now)) return false;
    return true;
  }

  static int? _mins(String? t) {
    final m = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(t ?? '');
    return m == null ? null : int.parse(m[1]!) * 60 + int.parse(m[2]!);
  }

  bool _inWindow(Promotion p, DateTime now) {
    final from = _mins(p.fromTime), to = _mins(p.toTime);
    final cur = now.hour * 60 + now.minute;
    final dow = now.weekday % 7; // Dart: Mon=1..Sun=7 → 0 = Sunday
    if (from == null || to == null) return p.days.isEmpty || p.days.contains(dow);
    if (from <= to) return (p.days.isEmpty || p.days.contains(dow)) && cur >= from && cur < to;
    // wraps midnight: the evening part counts for today's day, the early part for the day before's window
    if (cur >= from) return p.days.isEmpty || p.days.contains(dow);
    return cur < to && (p.days.isEmpty || p.days.contains((dow + 6) % 7));
  }

  bool _targets(Promotion p, PromoLine l) => switch (p.target) {
    'category' => l.categoryId != null && p.categoryIds.contains(l.categoryId),
    'products' => p.productIds.contains(l.productId),
    _ => true,
  };

  Map<String, int> _compute(Promotion p, List<PromoLine> t) {
    final sub = t.fold<int>(0, (s, l) => s + l.totalMinor);
    switch (p.kind) {
      case 'bogo':
        return _bogo(p, t);
      case 'quantity_tier':
        final qty = t.fold<int>(0, (s, l) => s + l.qty);
        double pct = 0;
        for (final tier in p.tiers) {
          if (qty >= tier.minQty && tier.percent > pct) pct = tier.percent;
        }
        return pct > 0 ? _spread(t, (sub * pct / 100).round()) : {};
      case 'bundle_price':
        return _bundle(p, t);
      default: // percentage | fixed | time_window (its own base type)
        final fixed = p.baseType == 'fixed' && p.kind != 'percentage';
        final isFixed = p.kind == 'fixed' || (p.kind == 'time_window' && fixed);
        final amount = isFixed ? (p.value * _pow10(exp)).round().clamp(0, sub) : (sub * p.value / 100).round();
        return amount > 0 ? _spread(t, amount) : {};
    }
  }

  /// Cheapest [getQuantity] units of every buy+get group get [getDiscountPercent] off.
  Map<String, int> _bogo(Promotion p, List<PromoLine> t) {
    final buy = p.buyQuantity ?? 0, get = p.getQuantity ?? 0;
    if (buy < 1 || get < 1) return {};
    final units = <({String id, int price})>[for (final l in t) for (var i = 0; i < l.qty; i++) (id: l.id, price: l.unitMinor)]..sort((a, b) => b.price.compareTo(a.price));
    final group = buy + get;
    final out = <String, int>{};
    for (var g = 0; (g + 1) * group <= units.length; g++) {
      for (var k = 0; k < get; k++) {
        final u = units[g * group + buy + k];
        out[u.id] = (out[u.id] ?? 0) + (u.price * p.getDiscountPercent / 100).round();
      }
    }
    return out;
  }

  /// every [bundleQty] units (dearest first) cost [bundlePriceMinor] together
  Map<String, int> _bundle(Promotion p, List<PromoLine> t) {
    final n = p.bundleQty ?? 0, price = p.bundlePriceMinor ?? 0;
    if (n < 2 || price <= 0) return {};
    final units = <({String id, int price})>[for (final l in t) for (var i = 0; i < l.qty; i++) (id: l.id, price: l.unitMinor)]..sort((a, b) => b.price.compareTo(a.price));
    final out = <String, int>{};
    for (var g = 0; (g + 1) * n <= units.length; g++) {
      final chunk = units.sublist(g * n, (g + 1) * n);
      final saved = chunk.fold<int>(0, (s, u) => s + u.price) - price;
      if (saved <= 0) continue;
      // spread the saving over the chunk's units in proportion to price, remainder on the first
      final total = chunk.fold<int>(0, (s, u) => s + u.price);
      var left = saved;
      for (var i = 0; i < chunk.length; i++) {
        final share = i == chunk.length - 1 ? left : (saved * chunk[i].price / total).floor();
        left -= share;
        out[chunk[i].id] = (out[chunk[i].id] ?? 0) + share;
      }
    }
    return out;
  }

  /// largest-remainder split of [amount] over the lines by value, so the lines add up exactly
  Map<String, int> _spread(List<PromoLine> t, int amount) {
    final total = t.fold<int>(0, (s, l) => s + l.totalMinor);
    if (total <= 0 || amount <= 0) return {};
    final exact = [for (final l in t) amount * l.totalMinor / total];
    final floors = [for (final e in exact) e.floor()];
    var left = amount - floors.fold<int>(0, (s, v) => s + v);
    final order = List.generate(t.length, (i) => i)..sort((a, b) => (exact[b] - floors[b]).compareTo(exact[a] - floors[a]));
    for (var n = 0; left > 0 && n < order.length; n++, left--) {
      floors[order[n]]++;
    }
    return {for (var i = 0; i < t.length; i++) if (floors[i] > 0) t[i].id: floors[i]};
  }
}

/// Which results need a manager: a sale priced below cost, or a total discount above the store's maximum (percent of the subtotal).
class PromotionGuard {
  const PromotionGuard({this.maxDiscountPercent});
  final double? maxDiscountPercent;

  /// [costMinorByLine] = unit cost × qty per line id (lines without a known cost are ignored).
  bool needsManager({required List<PromoLine> lines, required PromoResult result, int extraDiscountMinor = 0, Map<String, int> costMinorByLine = const {}}) {
    final sub = lines.fold<int>(0, (s, l) => s + l.totalMinor);
    final off = result.totalMinor + extraDiscountMinor;
    if (maxDiscountPercent != null && sub > 0 && off * 100 > sub * maxDiscountPercent!) return true;
    for (final l in lines) {
      final cost = costMinorByLine[l.id];
      if (cost == null) continue;
      if (l.totalMinor - result.lineMinor(l.id) < cost) return true;
    }
    return false;
  }
}
