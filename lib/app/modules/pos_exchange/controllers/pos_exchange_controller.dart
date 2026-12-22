import 'dart:async';

import 'package:get/get.dart';
import 'package:solvexo_pos/app/components/reason_picker_sheet.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/modules/pos_returns/controllers/pos_return_controller.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/utils/money.dart';

/// One new item in an exchange.
class ExchangeLine {
  ExchangeLine({required this.product, required this.variant, int qty = 1}) : qty = qty.obs;
  final PosProductModel product;
  final PosProductVariant variant;
  final RxInt qty;
  String get label {
    final opts = variant.options.map((o) => o.value).where((v) => v.isNotEmpty).join(' / ');
    return opts.isEmpty ? product.name : '${product.name} · $opts';
  }
}

/// L2: EXCHANGE. Starts from a sale (the Return flow's own loading, quantities, restock choices and credit estimate are reused), adds the new items
/// (search), prices them with the server's quote, shows the difference, and sends ONE request: the server makes the new sale and the return as a
/// linked pair (idempotent). Online only — the server says yes or no right away.
///
/// Money: both documents keep real tenders. The new sale is rung up in full on the chosen method; the return pays back the original method
/// (or store credit). The drawer is therefore right by construction: it gets (new total − returned value) in net. What the customer hands over is
/// only the DIFFERENCE, so the till sends `amountTendered = handed + returned value` and the server's change comes out right.
class PosExchangeController extends PosReturnController {
  // ignore: use_super_parameters
  PosExchangeController({PosRepository? repository, super.saleId, super.approval}) : _x = repository ?? PosRepository(), super(repository: repository);
  final PosRepository _x;

  final RxList<ExchangeLine> newLines = <ExchangeLine>[].obs;
  final RxList<PosProductModel> found = <PosProductModel>[].obs;
  final RxBool searching = false.obs;
  final Rxn<PosQuote> quote = Rxn<PosQuote>();
  final RxBool quoting = false.obs;
  final RxnString quoteProblem = RxnString();

  /// 'cash' or 'other' — what the customer pays the difference with (or what the new sale is rung up on when the store pays back).
  final RxString tender = 'cash'.obs;
  /// What the customer hands over for the difference (cash only); null = exactly the difference.
  final RxnDouble handed = RxnDouble();

  /// After success: the server's exchange result (`data`).
  final Rxn<Map<String, dynamic>> exchange = Rxn<Map<String, dynamic>>();

  int _quoteTicket = 0;

  // ── new items ───────────────────────────────────────────────────────────────
  Future<void> search(String q) async {
    final text = q.trim();
    if (text.length < 2) {
      found.clear();
      return;
    }
    searching.value = true;
    try {
      final s = sale.value;
      final r = await _x.searchProducts(storeId: s?.storeId ?? '', q: text);
      found.assignAll(r);
    } finally {
      searching.value = false;
    }
  }

  void addVariant(PosProductModel p, PosProductVariant v) {
    final i = newLines.indexWhere((l) => l.variant.variantId == v.variantId);
    if (i >= 0) {
      newLines[i].qty.value++;
    } else {
      newLines.add(ExchangeLine(product: p, variant: v));
    }
    unawaited(requote());
  }

  void setNewQty(ExchangeLine l, int q) {
    if (q <= 0) {
      newLines.remove(l);
    } else {
      l.qty.value = q;
    }
    unawaited(requote());
  }

  List<Map<String, dynamic>> _newItems() => [
        for (final l in newLines) {'productId': l.product.productId, 'variantId': l.variant.variantId, 'qty': l.qty.value, 'unitPrice': l.variant.price},
      ];

  /// Price the new items on the server (the same quote a normal sale uses). The latest request wins.
  Future<void> requote() async {
    final ticket = ++_quoteTicket;
    quoteProblem.value = null;
    final s = sale.value;
    if (newLines.isEmpty || s == null) {
      quote.value = null;
      return;
    }
    quoting.value = true;
    try {
      final r = await _x.quoteSale(storeId: s.storeId, items: _newItems(), customerId: s.customerId);
      if (ticket != _quoteTicket) return;
      quote.value = r.quote;
      if (r.quote == null) quoteProblem.value = r.message ?? 'Could not price the new items. Check the connection — an exchange needs the server.';
    } finally {
      if (ticket == _quoteTicket) quoting.value = false;
    }
  }

  // ── the difference ──────────────────────────────────────────────────────────
  int? get newTotalMinor {
    final q = quote.value;
    if (q == null) return null;
    return _toMinor(q.total, q.currencyExponent);
  }

  /// New items − returned items, in minor units (an estimate from the line nets; the server's figure is final). Positive = the customer pays.
  int? get netMinor {
    final n = newTotalMinor, r = estimateMinor;
    if (n == null || r == null) return null;
    return n - r;
  }

  String get direction {
    final n = netMinor;
    if (n == null) return '';
    return n > 0 ? 'customer_pays' : (n < 0 ? 'store_refunds' : 'even');
  }

  bool get canConfirm => hasSelection && restockReasonsComplete && newLines.isNotEmpty && quote.value != null && !quoting.value && !processing.value;

  static int _toMinor(double v, int exp) => (v * _p(exp)).round();
  static int _p(int e) => e <= 0 ? 1 : List.filled(e, 10).fold<int>(1, (a, b) => a * b);

  Map<String, dynamic> _saleBody(PosQuote q, String employeeId, String sessionId, String registerId) {
    final s = sale.value!;
    final total = q.total;
    final returned = (estimateMinor ?? 0) / _p(q.currencyExponent);
    final net = total - returned;
    final due = net > 0 ? net : 0.0;
    final give = (handed.value ?? due);
    return {
      'storeId': s.storeId,
      'sessionId': sessionId,
      'registerId': registerId,
      'employeeId': employeeId,
      'items': _newItems(),
      'clientTotal': total,
      'settingsVersion': q.settingsVersion,
      'clientCreatedAt': DateTime.now().toUtc().toIso8601String(),
      'paymentMethod': tender.value,
      if (tender.value == 'cash') 'amountTendered': give + returned,
      'customerName': s.customerName.isEmpty ? 'Walk-in' : s.customerName,
      if ((s.customerId ?? '').isNotEmpty) 'customerId': s.customerId,
      'notes': 'Exchange of ${s.invoice?.number ?? s.saleNumber}',
      'status': 'completed',
    };
  }

  /// Confirm the exchange. Same guards as a return (one request in flight; the reason picker and a manager's approval included).
  Future<bool> confirmExchange() async {
    final s = sale.value;
    final q = quote.value;
    if (s == null || q == null || processing.value || !canConfirm) return false;
    if (tender.value == 'cash' && (netMinor ?? 0) > 0 && handed.value != null && handed.value! + 1e-9 < (netMinor! / _p(q.currencyExponent))) {
      error.value = 'The amount handed over is less than the difference.';
      return false;
    }
    processing.value = true;
    error.value = null;
    try {
      final why = await ReasonPicker.ask(PosReasonKind.refund);
      if (why == null) return false;
      final employeeId = await AppPreferences.getPosEmployeeId() ?? '';
      final sessionId = await AppPreferences.getPosSessionId() ?? '';
      final registerId = await AppPreferences.getPosRegisterId() ?? '';
      if (sessionId.isEmpty) {
        error.value = 'No active session. Open a register first.';
        return false;
      }
      final body = _saleBody(q, employeeId, sessionId, registerId);
      final toCredit = refundTo.value == 'store_credit' && canChooseRefundTo ? 'store_credit' : null;
      Future<({Map<String, dynamic>? data, String? message})> send([String? approver]) => _x.exchangeSale(
            s.id,
            returnItems: [
              for (final e in qty.entries)
                {'saleItemId': e.key, 'qty': e.value, if (!restocks(e.key)) ...{'restock': false, 'restockReason': (restockReason[e.key] ?? '').trim()}},
            ],
            saleBody: body,
            reasonCode: why.code,
            reason: why.note,
            receiptPresented: receiptPresented.value ? null : false,
            approverToken: approver,
            refundTo: toCredit,
          );
      var r = await send();
      if (r.data == null && _x.lastErrorCode == 'RETURN_NEEDS_MANAGER') {
        final token = await approvalFor(PosReturnController.approvalText(_x.lastErrorReasons), _x);
        if (token == null) return false;
        r = await send(token);
      }
      if (r.data == null) {
        error.value = switch (_x.lastErrorCode) {
          'OPEN_SHIFT_REQUIRED' => 'Open a shift on this register before paying a cash refund.',
          'RESTOCK_REASON_REQUIRED' => 'Say why the items that are not going back on the shelf are not restocked.',
          'RETURN_NEEDS_MANAGER' => 'A manager must approve this exchange.',
          'EXCHANGE_INCOMPLETE' => 'The new sale was made but the return did not finish. Press Confirm again to finish it — nothing will be doubled.',
          'PAYMENT_SHORT' => 'The amount handed over does not cover the new items.',
          _ => r.message ?? 'Could not complete the exchange.',
        };
        return false;
      }
      exchange.value = r.data;
      resultAmount = ((r.data!['returnedMinor'] as num?) ?? 0) / _p(s.currencyExponent);
      return true;
    } finally {
      processing.value = false;
    }
  }

  String fmt(num minor) => money(minor);
  String fmtAbs(int minor) => Money.format(minor.abs() / _p(sale.value?.currencyExponent ?? 2), currency: sale.value?.currency, exponent: sale.value?.currencyExponent);
}
