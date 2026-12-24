import 'dart:async';

import 'package:get/get.dart';
import 'package:solvexo_pos/app/components/reason_picker_sheet.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/modules/pos_returns/controllers/pos_return_controller.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/utils/exchange_receipt.dart';
import 'package:solvexo_pos/utils/money.dart';
import 'package:solvexo_pos/utils/return_math.dart';
import 'package:solvexo_pos/utils/tax_document_escpos.dart';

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

/// L2.1: EXCHANGE. Starts from a sale (the Return flow's own loading, quantities, restock choices and credit estimate are reused) — handed in, or
/// FOUND by receipt number inside the screen — adds the new items (search), prices them with the server's quote, shows the difference, and sends ONE
/// request: the server makes the new sale and the return as a linked pair (idempotent). Online only for now — the server says yes or no right away.
///
/// Money: the value of the returned items is an internal "exchange credit" tender on the new sale (it moves no drawer / terminal money). Only the
/// DIFFERENCE moves real money: the customer pays it (cash, card on the bank terminal, bank/other, or a split), or the store pays it back
/// (original method, cash, or store credit). Cash change is worked out on the difference only.
class PosExchangeController extends PosReturnController {
  // ignore: use_super_parameters
  PosExchangeController({PosRepository? repository, super.saleId, super.approval, ThermalPrinterService? printer})
      : _x = repository ?? PosRepository(),
        _printerOverride = printer,
        super(repository: repository);
  final PosRepository _x;
  final ThermalPrinterService? _printerOverride;

  // ── find the sale (receipt no.: R…, OFF-, INV-, CN-) ─────────────────────────
  final RxList<PosSaleModel> foundSales = <PosSaleModel>[].obs;
  final RxBool finding = false.obs;
  final RxnString findMessage = RxnString();

  @override
  Future<void> load() async {
    if (saleId.isEmpty) {
      // no sale handed in: the screen opens on "Find sale"
      loading.value = false;
      return;
    }
    await super.load();
  }

  Future<void> findSale(String q) async {
    final text = q.trim();
    findMessage.value = null;
    foundSales.clear();
    if (text.isEmpty) return;
    finding.value = true;
    try {
      final storeId = await AppPreferences.getStoreId() ?? '';
      final r = await _x.lookupSales(storeId, text);
      foundSales.assignAll(r.where((s) => s.canRefund));
      if (r.isEmpty) {
        findMessage.value = 'No sale found for "$text".';
      } else if (foundSales.isEmpty) {
        findMessage.value = 'That sale cannot be exchanged (voided, fully returned or on hold).';
      } else if (foundSales.length == 1) {
        pickSale(foundSales.first);
      }
    } finally {
      finding.value = false;
    }
  }

  /// Start the exchange from this sale (a fresh selection).
  void pickSale(PosSaleModel s) {
    sale.value = s;
    error.value = null;
    qty.clear();
    restock.clear();
    restockReason.clear();
    refundChoice.value = 'original';
    unawaited(reloadCreditLedger());
    unawaited(requote());
  }

  /// Back to "Find sale".
  void changeSale() {
    sale.value = null;
    foundSales.clear();
    qty.clear();
    quote.value = null;
  }

  // ── new items ───────────────────────────────────────────────────────────────
  final RxList<ExchangeLine> newLines = <ExchangeLine>[].obs;
  final RxList<PosProductModel> found = <PosProductModel>[].obs;
  final RxBool searching = false.obs;
  final Rxn<PosQuote> quote = Rxn<PosQuote>();
  final RxBool quoting = false.obs;
  final RxnString quoteProblem = RxnString();
  int _quoteTicket = 0;

  Future<void> search(String q) async {
    final text = q.trim();
    if (text.length < 2) {
      found.clear();
      return;
    }
    searching.value = true;
    try {
      found.assignAll(await _x.searchProducts(storeId: sale.value?.storeId ?? (await AppPreferences.getStoreId() ?? ''), q: text));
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
    return q == null ? null : _toMinor(q.total, q.currencyExponent);
  }

  /// New items − returned items, in minor units (an estimate from the line nets; the server's figure is final). Positive = the customer pays.
  int? get netMinor {
    final n = newTotalMinor, r = estimateMinor;
    return (n == null || r == null) ? null : n - r;
  }

  String get direction {
    final n = netMinor;
    if (n == null) return '';
    return n > 0 ? 'customer_pays' : (n < 0 ? 'store_refunds' : 'even');
  }

  // ── how the difference is settled ───────────────────────────────────────────
  /// The customer pays the difference with: 'cash' | 'card' | 'other', or a split of cash + one non-cash method.
  final RxString payMethod = 'cash'.obs;
  final RxBool split = false.obs;
  /// the non-cash part of a split ('card' | 'other') and how much it is
  final RxString splitMethod = 'card'.obs;
  final RxnDouble splitAmount = RxnDouble();
  /// cash handed over (cash tender / the cash part of a split); null = exactly what is due
  final RxnDouble handed = RxnDouble();
  /// card on the bank terminal: the slip's approval code and the last 4 digits; bank / other: the reference
  final RxString approvalCode = ''.obs;
  final RxString last4 = ''.obs;
  final RxString reference = ''.obs;

  /// When the store pays back: 'original' (the method the items were paid with), 'cash' (from the drawer) or 'store_credit' (needs the customer's credit).
  final RxString refundChoice = 'original'.obs;
  void setRefundChoice(String v) {
    if (processing.value) return;
    if (v == 'store_credit' && !canChooseRefundTo) return;
    refundChoice.value = v;
  }

  bool get canConfirm => hasSelection && restockReasonsComplete && newLines.isNotEmpty && quote.value != null && !quoting.value && !processing.value;

  static int _toMinor(double v, int exp) => (v * _p(exp)).round();
  static int _p(int e) => e <= 0 ? 1 : List.filled(e, 10).fold<int>(1, (a, b) => a * b);

  /// The customer's real payment lines for a difference of [due] (major units); empty when nothing is due.
  List<Map<String, dynamic>> _paymentLines(double due) {
    if (due <= 0) return const [];
    Map<String, dynamic> nonCash(String m, double amount) => {
          'method': m,
          'amount': amount,
          if (m == 'card' && approvalCode.value.trim().isNotEmpty) 'approvalCode': approvalCode.value.trim(),
          if (m == 'card' && last4.value.trim().isNotEmpty) 'last4': last4.value.trim(),
          if (m == 'other' && reference.value.trim().isNotEmpty) 'reference': reference.value.trim(),
        };
    if (split.value) {
      final nc = (splitAmount.value ?? 0).clamp(0, due).toDouble();
      final cashDue = due - nc;
      return [
        if (nc > 0) nonCash(splitMethod.value, nc),
        if (cashDue > 0.0000001) {'method': 'cash', 'amount': handed.value ?? cashDue},
      ];
    }
    return switch (payMethod.value) {
      'card' => [nonCash('card', due)],
      'other' => [nonCash('other', due)],
      _ => [{'method': 'cash', 'amount': handed.value ?? due}],
    };
  }

  Map<String, dynamic> _saleBody(PosQuote q, String employeeId, String sessionId, String registerId) {
    final s = sale.value!;
    final returned = (estimateMinor ?? 0) / _p(q.currencyExponent);
    final due = double.parse((q.total - returned).toStringAsFixed(q.currencyExponent));
    final lines = _paymentLines(due > 0 ? due : 0);
    return {
      'storeId': s.storeId,
      'sessionId': sessionId,
      'registerId': registerId,
      'employeeId': employeeId,
      'items': _newItems(),
      'clientTotal': q.total,
      'settingsVersion': q.settingsVersion,
      'clientCreatedAt': DateTime.now().toUtc().toIso8601String(),
      // the server puts the returned value first (exchange credit); these lines are only what the customer pays for the DIFFERENCE
      'paymentMethod': lines.isEmpty ? 'cash' : (lines.length == 1 ? lines.first['method'] : 'cash'),
      if (lines.isNotEmpty) 'payments': lines,
      'customerName': s.customerName.isEmpty ? 'Walk-in' : s.customerName,
      if ((s.customerId ?? '').isNotEmpty) 'customerId': s.customerId,
      'notes': 'Exchange of ${s.invoice?.number ?? s.saleNumber}',
      'status': 'completed',
    };
  }

  /// After success: the server's exchange result (`data`) and the receipt built from it.
  final Rxn<Map<String, dynamic>> exchange = Rxn<Map<String, dynamic>>();
  ExchangeReceipt? receipt;
  final RxnString printNote = RxnString();

  /// Confirm the exchange. Same guards as a return (one request in flight; the reason picker and a manager's approval included).
  Future<bool> confirmExchange() async {
    final s = sale.value;
    final q = quote.value;
    if (s == null || q == null || processing.value || !canConfirm) return false;
    final due = (netMinor ?? 0) / _p(q.currencyExponent);
    if (due > 0 && !split.value && payMethod.value == 'cash' && handed.value != null && handed.value! + 1e-9 < due) {
      error.value = 'The amount handed over is less than the difference.';
      return false;
    }
    if (due > 0 && split.value && ((splitAmount.value ?? 0) <= 0 || (splitAmount.value ?? 0) >= due)) {
      error.value = 'For a split, enter the ${splitMethod.value == 'card' ? 'card' : 'bank / other'} part — more than 0 and less than the difference.';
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
      final toWhere = (netMinor ?? 0) < 0 && refundChoice.value != 'original' ? refundChoice.value : null;
      final items = [
        for (final e in qty.entries) {'saleItemId': e.key, 'qty': itemById(e.key)?.serverQty(e.value) ?? e.value, if (!restocks(e.key)) ...{'restock': false, 'restockReason': (restockReason[e.key] ?? '').trim()}},
      ];
      Future<({Map<String, dynamic>? data, String? message})> send([String? approver]) => _x.exchangeSale(
            s.id,
            returnItems: items,
            saleBody: body,
            reasonCode: why.code,
            reason: why.note,
            receiptPresented: receiptPresented.value ? null : false,
            approverToken: approver,
            refundTo: toWhere,
          );
      var r = await send();
      if (r.data == null && _x.lastErrorCode == 'RETURN_NEEDS_MANAGER') {
        final token = await approvalFor(PosReturnController.approvalText(_x.lastErrorReasons), _x);
        if (token == null) return false;
        r = await send(token);
      }
      if (r.data == null) {
        error.value = switch (_x.lastErrorCode) {
          'OPEN_SHIFT_REQUIRED' => 'Open a shift on this register before paying cash.',
          'RESTOCK_REASON_REQUIRED' => 'Say why the items that are not going back on the shelf are not restocked.',
          'RETURN_NEEDS_MANAGER' => 'A manager must approve this exchange.',
          'EXCHANGE_INCOMPLETE' => 'The new sale was made but the return did not finish. Press Confirm again to finish it — nothing will be doubled.',
          'EXCHANGE_RAAST_NOT_SUPPORTED' => 'A sale paid with Raast cannot be exchanged yet. Make a return and a new sale instead.',
          'PAYMENT_SHORT' => 'The payment does not cover the difference.',
          'CARD_APPROVAL_REQUIRED' => 'Enter the approval code from the card slip.',
          _ => r.message ?? 'Could not complete the exchange.',
        };
        return false;
      }
      exchange.value = r.data;
      resultAmount = ((r.data!['returnedMinor'] as num?) ?? 0) / _p(s.currencyExponent);
      receipt = _buildReceipt(s, r.data!);
      return true;
    } finally {
      processing.value = false;
    }
  }

  // ── the one exchange receipt ────────────────────────────────────────────────
  ExchangeReceipt _buildReceipt(PosSaleModel s, Map<String, dynamic> d) {
    int minor(dynamic v) => (v as num?)?.toInt() ?? 0;
    final newSale = (d['sale'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final ret = (d['returned'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final note = (ret['creditNote'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    // returned lines: this till's own credit estimate per line, last line trued up to the server's total
    final back = <ExchangeReceiptLine>[];
    for (final e in qty.entries) {
      final it = s.items.firstWhereOrNull((i) => i.saleItemId == e.key);
      if (it == null) continue;
      final m = (it.netMinor != null && it.taxMinor != null) ? returnCredit(LineAmounts(it.netMinor!, it.taxMinor!), it.soldUnits, it.refundedUnits, e.value).totalMinor : 0;
      back.add(it.isWeighed ? ExchangeReceiptLine('${it.name} (${(e.value / 1000).toStringAsFixed(3)} kg)', 1, m) : ExchangeReceiptLine(it.name, e.value, m));
    }
    final returnedMinor = minor(d['returnedMinor']);
    if (back.isNotEmpty) {
      final diff = returnedMinor - back.fold<int>(0, (a, l) => a + l.amountMinor);
      final last = back.removeLast();
      back.add(ExchangeReceiptLine(last.name, last.qty, last.amountMinor + diff));
    }
    final taken = <ExchangeReceiptLine>[
      for (final i in (newSale['items'] as List? ?? const []).whereType<Map>())
        ExchangeReceiptLine('${i['name'] ?? ''}', (i['qty'] as num?)?.toInt() ?? 1, minor(i['lineTotalMinor'] ?? (((i['lineTotal'] as num?) ?? 0) * _p(s.currencyExponent)).round())),
    ];
    final paid = <ExchangeReceiptMoney>[];
    for (final p in (newSale['payments'] as List? ?? const []).whereType<Map>()) {
      final m = '${p['method']}';
      if (m == 'exchange_credit') continue;
      final term = (p['terminal'] as Map?)?.cast<String, dynamic>();
      final detail = [
        if ((term?['approvalCode'] ?? '').toString().isNotEmpty) 'slip ${term!['approvalCode']}',
        if ((term?['last4'] ?? '').toString().isNotEmpty) '····${term!['last4']}',
        if (m != 'card' && (p['reference'] ?? '').toString().isNotEmpty) 'ref ${p['reference']}',
      ].join(' ');
      paid.add(ExchangeReceiptMoney(m, _toMinor(((p['amount'] as num?) ?? 0).toDouble(), s.currencyExponent), detail: detail.isEmpty ? null : detail));
    }
    final back2 = <ExchangeReceiptMoney>[
      for (final t in (ret['tenders'] as List? ?? const []).whereType<Map>())
        if ('${t['method']}' != 'exchange_credit') ExchangeReceiptMoney('${t['method']}', _toMinor(((t['amount'] as num?) ?? 0).toDouble(), s.currencyExponent)),
    ];
    return ExchangeReceipt(
      currency: s.currency,
      exponent: s.currencyExponent,
      returned: back,
      taken: taken,
      returnedMinor: returnedMinor,
      newMinor: minor(d['newMinor']),
      exchangeCreditMinor: minor(d['exchangeCreditMinor']),
      netMinor: minor(d['netMinor']),
      paidByCustomer: paid,
      paidBack: back2,
      fromSaleNumber: s.invoice?.number ?? s.saleNumber,
      newSaleNumber: ((newSale['invoice'] as Map?)?['number'] ?? newSale['saleNumber'])?.toString(),
      creditNoteNumber: note['number']?.toString(),
      when: DateTime.now(),
      change: newSale['changeGivenMinor'] == null ? null : minor(newSale['changeGivenMinor']),
    );
  }

  ThermalPrinterService? get _printer => _printerOverride ?? (Get.isRegistered<ThermalPrinterService>() ? Get.find<ThermalPrinterService>() : null);

  /// Print the combined receipt on the thermal printer (the invoice and the credit note reprint separately from the sale).
  Future<void> printReceipt() async {
    final r = receipt;
    if (r == null || processing.value) return;
    printNote.value = null;
    final pr = _printer;
    if (pr == null || !pr.hasSavedPrinter) {
      printNote.value = 'No printer is set up. Go to Settings → Receipt printer.';
      return;
    }
    try {
      final err = await pr.printDocument((cols) => TaxDocumentEscPos.exchangeReceipt(r, cols: cols));
      printNote.value = err ?? 'Printed.';
    } catch (_) {
      printNote.value = 'Printing failed.';
    }
  }

  String fmt(num minor) => money(minor);
  String fmtAbs(int minor) => Money.format(minor.abs() / _p(sale.value?.currencyExponent ?? 2), currency: sale.value?.currency, exponent: sale.value?.currencyExponent);
}
