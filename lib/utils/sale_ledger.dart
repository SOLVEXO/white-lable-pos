import 'dart:convert';

import 'package:solvexo_pos/utils/pos_totals.dart';

/// L2.2 — the on-device SALE LEDGER: what each sale carried per line (qty, unit price, its share of discount and tax), how it was paid and who
/// bought, kept for the store's return window so a return or exchange can be worked out without the server. The server stays the final judge:
/// the till sends the credit it worked out (`expectedCreditMinor`) and the server refuses a different number.
///
/// Money maths below is the server's own (pos-documents.util.ts) in integer minor units — `allocateLargestRemainder`, `lineBreakdown`,
/// `cumulativeShare`, `returnLineAmounts` — so the till's number and the server's agree to the minor unit.

int divRound(int a, int b) => b <= 0 ? 0 : (2 * a + b) ~/ (2 * b);

/// Splits [total] over [weights] by the largest remainder (ties → the earlier line), exactly as the server does.
List<int> allocateLargestRemainder(int total, List<int> weights) {
  final n = weights.length;
  final out = List<int>.filled(n, 0);
  final sum = weights.fold<int>(0, (a, b) => a + b);
  if (n == 0 || total <= 0 || sum <= 0) return out;
  final rem = <({int i, int r})>[];
  var used = 0;
  for (var i = 0; i < n; i++) {
    final exact = total * weights[i];
    final q = exact ~/ sum;
    out[i] = q;
    used += q;
    rem.add((i: i, r: exact - q * sum));
  }
  rem.sort((a, b) => b.r != a.r ? b.r.compareTo(a.r) : a.i.compareTo(b.i));
  for (var k = 0; k < total - used; k++) {
    out[rem[k % n].i] += 1;
  }
  return out;
}

int cumulativeShare(int totalMinor, int soldQty, int n) {
  if (soldQty <= 0 || n <= 0) return 0;
  if (n >= soldQty) return totalMinor;
  return divRound(totalMinor * n, soldQty);
}

/// One sale line (or a part of one) in minor units.
class LineMoney {
  const LineMoney({required this.gross, required this.discount, required this.tax});
  final int gross, discount, tax;
  int get net => gross - discount;
  int get total => net + tax;
}

/// Every line's share of the sale's discount and tax (Σ lines = the sale).
List<LineMoney> lineBreakdown(List<({int gross, bool taxable})> lines, int discountMinor, int taxMinor) {
  final disc = allocateLargestRemainder(discountMinor, [for (final l in lines) l.gross]);
  final nets = [for (var i = 0; i < lines.length; i++) lines[i].gross - disc[i]];
  final tax = allocateLargestRemainder(taxMinor, [for (var i = 0; i < lines.length; i++) lines[i].taxable ? nets[i] : 0]);
  return [for (var i = 0; i < lines.length; i++) LineMoney(gross: lines[i].gross, discount: disc[i], tax: tax[i])];
}

/// What returning [qty] more units of a line sold in [soldQty] (of which [returnedQty] already came back) credits.
LineMoney returnLineAmounts(LineMoney line, int soldQty, int returnedQty, int qty) {
  int part(int v) => cumulativeShare(v, soldQty, returnedQty + qty) - cumulativeShare(v, soldQty, returnedQty);
  return LineMoney(gross: part(line.gross), discount: part(line.discount), tax: part(line.tax));
}

class LedgerLine {
  LedgerLine({required this.index, required this.name, required this.qty, required this.unitMinor, required this.money, this.variantId, this.productId, this.isCustom = false, this.returnedQty = 0, this.weighed = false});
  final int index;
  final String name;
  final String? variantId, productId;
  final int qty, unitMinor;
  final bool isCustom;

  /// FIX-2: a weighed line — [qty] and [returnedQty] are GRAMS and [unitMinor] is the price per kg, so a part-weight return prorates on integers
  /// exactly as the server does (credit = price × returned weight, same rounding).
  final bool weighed;
  final LineMoney money;
  int returnedQty;

  int get returnable => qty - returnedQty;

  /// What the server takes for [units] of this line: kg for a weighed line.
  num serverQty(int units) => weighed ? units / 1000 : units;

  /// "350 g" style text for weighed lines, the plain count otherwise.
  String unitsText(int units) => weighed ? '${(units / 1000).toStringAsFixed(3)} kg' : '$units';

  Map<String, dynamic> toJson() => {
    'i': index, 'n': name, 'q': qty, 'u': unitMinor, 'g': money.gross, 'd': money.discount, 't': money.tax, 'rq': returnedQty,
    if (variantId != null) 'v': variantId, if (productId != null) 'p': productId, if (isCustom) 'c': true, if (weighed) 'w': true,
  };
  factory LedgerLine.fromJson(Map<String, dynamic> j) => LedgerLine(
    index: j['i'] as int, name: j['n'] as String, qty: j['q'] as int, unitMinor: j['u'] as int,
    money: LineMoney(gross: j['g'] as int, discount: j['d'] as int, tax: j['t'] as int),
    variantId: j['v'] as String?, productId: j['p'] as String?, isCustom: j['c'] == true, returnedQty: (j['rq'] as int?) ?? 0, weighed: j['w'] == true,
  );
}

class LedgerTender {
  const LedgerTender(this.method, this.amountMinor, {this.approvalCode, this.last4});
  final String method;
  final int amountMinor;
  final String? approvalCode, last4;
  Map<String, dynamic> toJson() => {'m': method, 'a': amountMinor, if (approvalCode != null) 'ac': approvalCode, if (last4 != null) 'l4': last4};
  factory LedgerTender.fromJson(Map<String, dynamic> j) => LedgerTender(j['m'] as String, j['a'] as int, approvalCode: j['ac'] as String?, last4: j['l4'] as String?);
}

/// A return / exchange made on this till against a ledger sale (so "already returned" is known even before the server has heard of it).
class LedgerReturn {
  const LedgerReturn({required this.key, required this.at, required this.lines, required this.creditMinor});
  final String key;
  final DateTime at;
  final Map<int, int> lines; // line index → qty
  final int creditMinor;
  Map<String, dynamic> toJson() => {'k': key, 'at': at.toUtc().toIso8601String(), 'l': {for (final e in lines.entries) '${e.key}': e.value}, 'c': creditMinor};
  factory LedgerReturn.fromJson(Map<String, dynamic> j) => LedgerReturn(
    key: j['k'] as String, at: DateTime.parse(j['at'] as String), creditMinor: j['c'] as int,
    lines: {for (final e in (j['l'] as Map).entries) int.parse('${e.key}'): e.value as int},
  );
}

/// Why a return from the ledger cannot be made without the server (shown to the cashier as plain text).
class LedgerRefusal implements Exception {
  LedgerRefusal(this.code, this.message);
  final String code, message;
  @override
  String toString() => message;
}

class LedgerSale {
  LedgerSale({
    required this.key, required this.storeId, required this.createdAt, required this.exponent, required this.lines, required this.tenders,
    required this.totalMinor, this.localNumber, this.serverNumber, this.serverSaleId, this.invoiceNumber, this.customerId, this.customerName = 'Walk-in',
    this.registerId, this.sessionId, List<LedgerReturn>? returns, this.currency,
  }) : returns = returns ?? [];

  final String key, storeId;
  String? localNumber, serverNumber, serverSaleId, invoiceNumber;
  final DateTime createdAt;
  final int exponent;
  final String? currency;
  final List<LedgerLine> lines;
  final List<LedgerTender> tenders;
  final int totalMinor;
  final String? customerId, registerId, sessionId;
  final String customerName;
  final List<LedgerReturn> returns;

  bool get isSynced => serverSaleId != null;

  /// Quantity of line [i] still returnable, counting returns made on this till.
  int returnable(int i) => lines[i].returnable;

  bool get fullyReturned => lines.every((l) => l.returnable <= 0);

  /// The credit for returning [qty] of each line index (qty > 0). Throws [LedgerRefusal] for a quantity that is not there.
  ({int creditMinor, List<({int index, int qty, LineMoney money})> parts}) credit(Map<int, int> qty) {
    final parts = <({int index, int qty, LineMoney money})>[];
    var sum = 0;
    for (final e in qty.entries) {
      if (e.value <= 0) continue;
      if (e.key < 0 || e.key >= lines.length) throw LedgerRefusal('RETURN_BAD_LINE', 'That line is not on the sale.');
      final l = lines[e.key];
      if (e.value > l.returnable) throw LedgerRefusal('RETURN_TOO_MANY', 'Only ${l.unitsText(l.returnable)} of "${l.name}" can still be returned.');
      final m = returnLineAmounts(l.money, l.qty, l.returnedQty, e.value);
      parts.add((index: e.key, qty: e.value, money: m));
      sum += m.total;
    }
    return (creditMinor: sum, parts: parts);
  }

  /// Records a return made on this till (so the next one sees the reduced quantities).
  void recordReturn(LedgerReturn r) {
    if (returns.any((x) => x.key == r.key)) return;
    for (final e in r.lines.entries) {
      lines[e.key].returnedQty += e.value;
    }
    returns.add(r);
  }

  /// What was paid with each tender ("cash" / "card" / …), excluding exchange credit lines that carry no money.
  int paidWith(String method) => tenders.where((t) => t.method == method).fold(0, (a, t) => a + t.amountMinor);
  bool get paidAllCash => tenders.isNotEmpty && tenders.every((t) => t.method == 'cash');

  Map<String, dynamic> toJson() => {
    'key': key, 'store': storeId, 'at': createdAt.toUtc().toIso8601String(), 'exp': exponent, 'cur': currency,
    'lines': [for (final l in lines) l.toJson()], 'tenders': [for (final t in tenders) t.toJson()], 'total': totalMinor,
    'ln': localNumber, 'sn': serverNumber, 'sid': serverSaleId, 'inv': invoiceNumber, 'cid': customerId, 'cn': customerName, 'reg': registerId, 'ses': sessionId,
    'returns': [for (final r in returns) r.toJson()],
  };

  String encode() => jsonEncode(toJson());

  factory LedgerSale.fromJson(Map<String, dynamic> j) => LedgerSale(
    key: j['key'] as String, storeId: j['store'] as String, createdAt: DateTime.parse(j['at'] as String), exponent: j['exp'] as int, currency: j['cur'] as String?,
    lines: [for (final l in (j['lines'] as List)) LedgerLine.fromJson((l as Map).cast<String, dynamic>())],
    tenders: [for (final t in (j['tenders'] as List)) LedgerTender.fromJson((t as Map).cast<String, dynamic>())],
    totalMinor: j['total'] as int, localNumber: j['ln'] as String?, serverNumber: j['sn'] as String?, serverSaleId: j['sid'] as String?, invoiceNumber: j['inv'] as String?,
    customerId: j['cid'] as String?, customerName: (j['cn'] as String?) ?? 'Walk-in', registerId: j['reg'] as String?, sessionId: j['ses'] as String?,
    returns: [for (final r in (j['returns'] as List? ?? const [])) LedgerReturn.fromJson((r as Map).cast<String, dynamic>())],
  );

  /// A sale made on this till (local-first or online): lines from the cart, discount and tax as [PosTotals] worked them out (the server recomputes and
  /// agrees to the minor unit, otherwise it records a price difference — and a return whose credit differs is stopped by `expectedCreditMinor`).
  factory LedgerSale.fromCart({
    required String key, required String storeId, required DateTime createdAt, required int exponent, required String? currency,
    required List<({String name, String? variantId, String? productId, int qty, int unitMinor, int grossMinor, bool taxable, bool isCustom})> items,
    required int discountMinor, required int taxMinor, required int totalMinor, required List<LedgerTender> tenders,
    String? localNumber, String? customerId, String customerName = 'Walk-in', String? registerId, String? sessionId,
    Map<int, int> gramsByLine = const {}, // line index → grams, for weighed lines (their unitMinor is then per kg)
  }) {
    final bd = lineBreakdown([for (final i in items) (gross: i.grossMinor, taxable: i.taxable)], discountMinor, taxMinor);
    return LedgerSale(
      key: key, storeId: storeId, createdAt: createdAt, exponent: exponent, currency: currency, totalMinor: totalMinor, tenders: tenders, localNumber: localNumber,
      customerId: customerId, customerName: customerName, registerId: registerId, sessionId: sessionId,
      lines: [
        for (var i = 0; i < items.length; i++)
          LedgerLine(
            index: i, name: items[i].name, qty: gramsByLine[i] ?? items[i].qty, unitMinor: items[i].unitMinor, money: bd[i], variantId: items[i].variantId, productId: items[i].productId,
            isCustom: items[i].isCustom, weighed: gramsByLine.containsKey(i),
          ),
      ],
    );
  }

  /// A sale the SERVER made (online path): its own per-line breakdown is stored on the sale, so nothing is recomputed here.
  factory LedgerSale.fromServerSale(Map<String, dynamic> s, {required int exponent, String? localNumber}) {
    int m(Object? v) => (v as num?)?.toInt() ?? 0;
    final items = (s['items'] as List? ?? const []).cast<Map>();
    final lines = <LedgerLine>[];
    for (var i = 0; i < items.length; i++) {
      final it = items[i].cast<String, dynamic>();
      final rawQty = (it['qty'] as num?) ?? 0;
      final weighed = it['soldBy'] == 'weight' || (it['soldBy'] == null && rawQty != rawQty.roundToDouble());
      final qty = weighed ? ((it['weightGrams'] as num?)?.toInt() ?? (rawQty * 1000).round()) : rawQty.toInt();
      final gross = m(it['lineTotalMinor']);
      final disc = m(it['discountShareMinor']);
      lines.add(LedgerLine(
        index: i, name: '${it['name'] ?? ''}', qty: qty, unitMinor: m(it['priceMinor']), money: LineMoney(gross: gross, discount: disc, tax: m(it['taxMinor'])),
        variantId: it['variantId']?.toString(), productId: it['productId']?.toString(), isCustom: it['isCustom'] == true, weighed: weighed,
        returnedQty: weighed ? (((it['refundedQty'] as num?) ?? 0) * 1000).round() : m(it['refundedQty']),
      ));
    }
    final pays = (s['payments'] as List? ?? const []).cast<Map>();
    final tenders = [
      for (final p in pays)
        LedgerTender('${p['method']}', m(p['amountMinor'] ?? ((p['amount'] as num? ?? 0) * _pow10(exponent)).round()),
            approvalCode: (p['terminal'] as Map?)?['approvalCode']?.toString(), last4: (p['terminal'] as Map?)?['last4']?.toString()),
    ];
    return LedgerSale(
      key: '${s['idempotencyKey'] ?? s['_id'] ?? s['id']}', storeId: '${s['storeId']}', createdAt: DateTime.tryParse('${s['clientCreatedAt'] ?? s['createdAt']}') ?? DateTime.now(),
      exponent: exponent, currency: s['currency'] as String?, totalMinor: m(s['totalMinor'] ?? ((s['total'] as num? ?? 0) * _pow10(exponent)).round()), lines: lines, tenders: tenders,
      localNumber: localNumber, serverNumber: s['saleNumber'] as String?, serverSaleId: '${s['_id'] ?? s['id']}', invoiceNumber: (s['invoice'] as Map?)?['number'] as String?,
      customerId: s['customerId']?.toString(), customerName: '${s['customerName'] ?? 'Walk-in'}', registerId: s['registerId']?.toString(), sessionId: s['sessionId']?.toString(),
    );
  }

  static int _pow10(int e) {
    var v = 1;
    for (var i = 0; i < e; i++) {
      v *= 10;
    }
    return v;
  }

  /// Convenience for the cart: gross of a line from the unit price the way [PosTotals] counts it.
  static int grossOf(double unitPrice, num qty, int exponent) => PosTotalsAccess.lineMinor(unitPrice, qty, exponent);
}
