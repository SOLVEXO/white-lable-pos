import 'package:solvexo_pos/app/l10n/app_locale.dart';
import 'dart:async';
import 'dart:math';

import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart';
import 'package:solvexo_pos/app/data/local/pos_local_caches.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_settings_model.dart';
import 'package:solvexo_pos/app/data/services/catalog_sync_service.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/modules/pos_exchange/controllers/pos_exchange_controller.dart' show ExchangeLine;
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/utils/money.dart';
import 'package:solvexo_pos/utils/offline_returns.dart';
import 'package:solvexo_pos/utils/pos_role.dart';
import 'package:solvexo_pos/utils/pos_totals.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';
import 'package:solvexo_pos/utils/sale_ledger.dart';

/// L2.2 home-cart exchange mode: the new items the cashier already rang up in the home cart (non-custom lines), handed to the exchange screen.
class ExchangeSeed {
  const ExchangeSeed(this.lines, {this.onSaved});
  final List<({PosProductModel product, PosProductVariant variant, int qty})> lines;

  /// called the moment the exchange is saved (the home cart clears itself)
  final void Function()? onSaved;
}

/// Where this till stands: store, open shift, who is signed in.
class OfflineReturnContext {
  const OfflineReturnContext({required this.storeId, required this.sessionId, required this.registerId, required this.employeeId, this.employeeToken, this.cashier, this.registerName, this.settings});
  final String storeId, sessionId, registerId, employeeId;
  final String? employeeToken, cashier, registerName;
  final PosSettingsModel? settings;
}

/// L2.2 — a RETURN or EXCHANGE made without the server, from the on-device sale ledger. Find the sale (R… / OFF- / INV- number, or the receipt's QR key),
/// pick lines and quantities, (exchange: add the new items from the till's own catalogue, priced locally), and the till works out the credit. The row is
/// queued behind the original sale and replayed; the server re-checks everything and the credit (`expectedCreditMinor`) — a different number parks the row
/// for a manager and never pays out silently. Cash refund / cash difference works fully offline; card, bank and store-credit legs say so at once.
class OfflineReturnController extends GetxController {
  OfflineReturnController({
    this.exchange = false,
    PendingSaleSyncService? sync,
    Future<List<PosProductModel>> Function(String storeId)? catalog,
    Future<OfflineReturnRules> Function(OfflineReturnContext ctx)? rules,
    Future<OfflineReturnContext> Function()? context,
    DateTime Function()? clock,
    ThermalPrinterService? printer,
    ExchangeSeed? seed,
  })  : _seed = seed,
        _syncOverride = sync,
        _catalog = catalog,
        _rules = rules,
        _context = context,
        _clock = clock ?? DateTime.now,
        _printerOverride = printer;

  final bool exchange;
  final ExchangeSeed? _seed;
  final PendingSaleSyncService? _syncOverride;
  final Future<List<PosProductModel>> Function(String storeId)? _catalog;
  final Future<OfflineReturnRules> Function(OfflineReturnContext ctx)? _rules;
  final Future<OfflineReturnContext> Function()? _context;
  final DateTime Function() _clock;
  final ThermalPrinterService? _printerOverride;
  PendingSaleSyncService get _sync => _syncOverride ?? Get.find<PendingSaleSyncService>();

  @override
  void onInit() {
    super.onInit();
    for (final l in _seed?.lines ?? const <({PosProductModel product, PosProductVariant variant, int qty})>[]) {
      newLines.add(ExchangeLine(product: l.product, variant: l.variant, qty: l.qty));
    }
  }

  // ── find ──
  final RxList<LedgerSale> found = <LedgerSale>[].obs;
  final Rxn<LedgerSale> sale = Rxn<LedgerSale>();
  final RxnString findMessage = RxnString();
  final RxBool finding = false.obs;

  static const notHereMessage = 'This sale is not on this till — it is older than 30 days, or it was made on another till. Connect to the internet to return it.';

  Future<OfflineReturnContext> ctx() async =>
      _context != null ? _context() : OfflineReturnContext(
        storeId: await AppPreferences.getStoreId() ?? '',
        sessionId: await AppPreferences.getPosSessionId() ?? '',
        registerId: await AppPreferences.getPosRegisterId() ?? '',
        employeeId: await AppPreferences.getPosEmployeeId() ?? '',
        employeeToken: await AppPreferences.getPosEmployeeToken(),
        cashier: await AppPreferences.getPosEmployeeName(),
        registerName: await AppPreferences.getPosRegisterName(),
        settings: (await SettingsCacheStore.instance.load(await AppPreferences.getStoreId() ?? ''))?.settings,
      );

  Future<void> find(String q) async {
    final text = q.trim();
    findMessage.value = null;
    found.clear();
    if (text.isEmpty) return;
    if (text.toUpperCase().startsWith('CN-')) {
      findMessage.value = 'A credit-note number can only be looked up with the internet. Use the sale\'s own receipt number.';
      return;
    }
    finding.value = true;
    try {
      final c = await ctx();
      final r = await _sync.ledgerFind(c.storeId, text);
      found.assignAll(r);
      if (r.isEmpty) {
        findMessage.value = notHereMessage;
      } else if (r.length == 1) {
        pick(r.first);
      }
    } finally {
      finding.value = false;
    }
  }

  void pick(LedgerSale s) {
    sale.value = s;
    qty.clear();
    problem.value = null;
    _recompute();
  }

  void changeSale() {
    sale.value = null;
    found.clear();
    qty.clear();
    problem.value = null;
    plan.value = null;
  }

  // ── what comes back ──
  final RxMap<int, int> qty = <int, int>{}.obs;
  final RxBool receiptPresented = true.obs;

  /// L2.3: the returned units go back on the shelf (local count straight away, the server's on sync). Off = damaged / not resellable.
  final RxBool restock = true.obs;
  final RxString reasonCode = 'wrong_item'.obs;

  void setQty(int line, int q) {
    final s = sale.value;
    if (s == null) return;
    final max = s.returnable(line);
    final v = q.clamp(0, max);
    if (v == 0) {
      qty.remove(line);
    } else {
      qty[line] = v;
    }
    _recompute();
  }

  // ── what goes out (exchange) ──
  final RxList<ExchangeLine> newLines = <ExchangeLine>[].obs;
  final RxList<PosProductModel> results = <PosProductModel>[].obs;
  List<PosProductModel>? _all;

  Future<void> search(String q) async {
    final t = q.trim().toLowerCase();
    if (t.length < 2) {
      results.clear();
      return;
    }
    final c = await ctx();
    _all ??= await (_catalog != null ? _catalog(c.storeId) : Get.find<CatalogSyncService>().loadAll(c.storeId));
    results.assignAll(_all!.where((p) => p.name.toLowerCase().contains(t) || p.variants.any((v) => v.sku.toLowerCase().contains(t) || (v.barcode ?? '') == t)).take(20));
  }

  void addVariant(PosProductModel p, PosProductVariant v) {
    final i = newLines.indexWhere((l) => l.variant.variantId == v.variantId);
    if (i >= 0) {
      newLines[i].qty.value++;
    } else {
      newLines.add(ExchangeLine(product: p, variant: v));
    }
    _recompute();
  }

  void setNewQty(ExchangeLine l, int q) {
    if (q <= 0) {
      newLines.remove(l);
    } else {
      l.qty.value = q;
    }
    _recompute();
  }

  double _taxRate = 0;
  int _exp = Money.exponent;

  PosTotals? get newTotals => newLines.isEmpty
      ? null
      : PosTotals.compute([for (final l in newLines) (price: l.variant.price, qty: l.qty.value, taxable: true)], exponent: _exp, percentDiscount: false, discountInput: 0, taxRate: _taxRate);

  int get newTotalMinor => newTotals == null ? 0 : Money.toMinor(newTotals!.total, _exp);

  // ── the plan, live ──
  final Rxn<OfflineReturnPlan> plan = Rxn<OfflineReturnPlan>();
  final RxnString problem = RxnString();

  /// null while nothing is chosen / on a refusal ([problem] says why)
  int? get creditMinor => plan.value?.creditMinor;

  /// customer pays when > 0, the store pays back when < 0
  int? get netMinor => plan.value == null || !exchange ? null : newTotalMinor - plan.value!.creditMinor;

  OfflineReturnRules? _lastRules;

  Future<void> _recompute() async {
    final s = sale.value;
    problem.value = null;
    plan.value = null;
    if (s == null || qty.isEmpty) return;
    final ticket = ++_ticket;
    try {
      final c = await ctx();
      _taxRate = c.settings?.taxRate ?? _taxRate;
      _exp = c.settings?.currencyExponent ?? Money.exponent;
      final rules = await _rulesFor(c);
      _lastRules = rules;
      if (ticket != _ticket) return;
      plan.value = OfflineReturnPlanner.plan(s, Map<int, int>.of(qty), rules: rules, now: _clock(), receiptPresented: receiptPresented.value, exchangeNewTotalMinor: exchange ? newTotalMinor : null);
    } on LedgerRefusal catch (e) {
      if (ticket == _ticket) problem.value = e.message;
    }
  }

  int _ticket = 0;

  Future<OfflineReturnRules> _rulesFor(OfflineReturnContext c) async {
    if (_rules != null) return _rules(c);
    final st = c.settings;
    return OfflineReturnRules(
      cashierReturnsEnabled: st?.cashierReturnsEnabled ?? false,
      returnApprovalAboveMinor: st?.returnApprovalAboveMinor,
      returnApprovalAfterDays: st?.returnApprovalAfterDays,
      isManager: await PosRole.isCurrentEmployeeManager(),
    );
  }

  void setReceiptPresented(bool v) {
    receiptPresented.value = v;
    _recompute();
  }

  // ── paying the difference (cash only offline) ──
  final RxString payMethod = 'cash'.obs;
  final RxnDouble handed = RxnDouble();

  void setPayMethod(String m) {
    payMethod.value = m;
    if (m != 'cash') {
      problem.value = 'Card, bank and other payments need the internet — the bank terminal and the server are involved. Take the difference in cash, or connect.';
    } else {
      _recompute();
    }
  }

  bool get payNeedsInternet => payMethod.value != 'cash';

  bool get canConfirm => plan.value != null && !processing.value && !payNeedsInternet && (!exchange || newLines.isNotEmpty) && sale.value != null;

  // ── confirm ──
  final RxBool processing = false.obs;
  final RxnString error = RxnString();
  final Rxn<ReceiptData> receipt = Rxn<ReceiptData>();
  final RxnString doneNumber = RxnString();
  final RxnString printNote = RxnString();

  static String _newKey(String prefix) {
    final r = Random.secure();
    return '$prefix-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${List.generate(6, (_) => r.nextInt(36).toRadixString(36)).join()}';
  }

  /// Queues the return / exchange. Returns false (with [error]) when it cannot be done offline.
  Future<bool> confirm({String? reason}) async {
    final s = sale.value;
    if (s == null || processing.value) return false;
    processing.value = true;
    error.value = null;
    try {
      final c = await ctx();
      if (c.sessionId.isEmpty) {
        error.value = 'No open shift. Open the register first.';
        return false;
      }
      final rules = _lastRules ?? await _rulesFor(c);
      final p = OfflineReturnPlanner.plan(s, Map<int, int>.of(qty), rules: rules, now: _clock(), receiptPresented: receiptPresented.value, exchangeNewTotalMinor: exchange ? newTotalMinor : null);
      if (exchange && newLines.isEmpty) {
        error.value = 'Add the new items.';
        return false;
      }
      final due = exchange ? newTotalMinor - p.creditMinor : 0;
      final cashDueMinor = due > 0 ? due : 0;
      if (cashDueMinor > 0 && handed.value != null && Money.toMinor(handed.value!, _exp) < cashDueMinor) {
        error.value = 'The amount handed over is less than the difference.';
        return false;
      }
      final now = _clock();
      final key = _newKey(exchange ? 'xch' : 'rtn');
      final items = [for (final e in p.qty.entries) {'lineIndex': e.key, 'qty': s.lines[e.key].serverQty(e.value), if (!restock.value) ...{'restock': false, 'restockReason': 'damaged'}}];
      // returned units that go back on the shelf lower the local "taken" count (negative delta), settled when this row syncs
      final back = <String, int>{};
      if (restock.value) {
        for (final e in p.qty.entries) {
          final v = s.lines[e.key].variantId;
          if (v != null && v.isNotEmpty && !s.lines[e.key].isCustom && !s.lines[e.key].weighed) back[v] = (back[v] ?? 0) - e.value;
        }
      }
      final body = <String, dynamic>{
        'storeId': c.storeId,
        'items': items,
        'reasonCode': reasonCode.value,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        if (c.registerId.isNotEmpty) 'registerId': c.registerId,
        if (!receiptPresented.value) 'receiptPresented': false,
        'expectedCreditMinor': p.creditMinor,
        'offline': true,
        'clientCreatedAt': now.toUtc().toIso8601String(),
      };
      final ret = LedgerReturn(key: key, at: now, lines: p.qty, creditMinor: p.creditMinor);
      final token = c.employeeToken;
      final prefix = PendingSaleLocalStore.registerCodeOf(c.registerName, c.registerId);
      ({String number, bool created}) res;
      ReceiptData build(String number) => _receipt(number, c, p, now);
      if (!exchange) {
        res = await _sync.enqueueReturn(
          envelope: {'storeId': c.storeId, 'sessionId': c.sessionId, 'registerId': c.registerId, 'employeeId': c.employeeId, 'idempotencyKey': key, 'clientCreatedAt': now.toUtc().toIso8601String()},
          originalKey: s.key,
          returnBody: body,
          ledgerReturn: (s.key, ret),
          stockTaken: back,
          buildReceipt: build,
          employeeToken: token,
          registerPrefix: prefix,
        );
      } else {
        final t = newTotals!;
        final saleBody = <String, dynamic>{
          'storeId': c.storeId,
          'sessionId': c.sessionId,
          'registerId': c.registerId,
          'employeeId': c.employeeId,
          'items': [for (final l in newLines) {'productId': l.product.productId, 'variantId': l.variant.variantId, 'qty': l.qty.value, 'unitPrice': l.variant.price}],
          'clientTotal': t.total,
          if (c.settings?.settingsVersion != null) 'settingsVersion': c.settings!.settingsVersion,
          'clientCreatedAt': now.toUtc().toIso8601String(),
          'idempotencyKey': key,
          'paymentMethod': 'cash',
          if (cashDueMinor > 0) 'payments': [{'method': 'cash', 'amount': handed.value ?? Money.fromMinor(cashDueMinor, _exp)}],
          'customerName': s.customerName,
          if ((s.customerId ?? '').isNotEmpty) 'customerId': s.customerId,
          'notes': 'Exchange of ${s.serverNumber ?? s.localNumber ?? s.key}',
          'status': 'completed',
        };
        final taken = <String, int>{for (final l in newLines) if (!l.variant.unlimitedStock) l.variant.variantId: l.qty.value};
        final newLedger = LedgerSale.fromCart(
          key: key,
          storeId: c.storeId,
          createdAt: now,
          exponent: _exp,
          currency: Money.currency,
          discountMinor: 0,
          taxMinor: Money.toMinor(t.tax, _exp),
          totalMinor: newTotalMinor,
          tenders: [LedgerTender('exchange_credit', min(p.creditMinor, newTotalMinor)), if (cashDueMinor > 0) LedgerTender('cash', cashDueMinor)],
          customerId: s.customerId,
          customerName: s.customerName,
          registerId: c.registerId,
          sessionId: c.sessionId,
          items: [
            for (final l in newLines)
              (name: l.label, variantId: l.variant.variantId, productId: l.product.productId, qty: l.qty.value, unitMinor: Money.toMinor(l.variant.price, _exp), grossMinor: LedgerSale.grossOf(l.variant.price, l.qty.value, _exp), taxable: true, isCustom: false),
          ],
        );
        res = await _sync.enqueueExchange(
          saleBody: saleBody,
          originalKey: s.key,
          returnBody: body,
          ledger: newLedger,
          ledgerReturn: (s.key, ret),
          stockTaken: {...taken, for (final e in back.entries) e.key: (taken[e.key] ?? 0) + e.value},
          buildReceipt: build,
          employeeToken: token,
          registerPrefix: prefix,
        );
      }
      doneNumber.value = res.number;
      receipt.value = build(res.number);
      sale.value = await _sync.ledgerByKey(s.key);
      _seed?.onSaved?.call();
      return true;
    } on LedgerRefusal catch (e) {
      error.value = e.message;
      return false;
    } finally {
      processing.value = false;
    }
  }

  ReceiptData _receipt(String number, OfflineReturnContext c, OfflineReturnPlan p, DateTime now) {
    String m(int minor) => Money.format(Money.fromMinor(minor, _exp));
    final s = p.sale;
    final st = c.settings;
    String? clean(String? x) => (x ?? '').trim().isEmpty ? null : x!.trim();
    final returned = [
      for (final part in p.parts) ReceiptLine(name: 'Returned: ${s.lines[part.index].name}', qtyAndPrice: '${s.lines[part.index].unitsText(part.qty)} × ${m(s.lines[part.index].unitMinor)}${s.lines[part.index].weighed ? '/kg' : ''}', total: '-${m(part.money.total)}'),
    ];
    final fresh = [
      for (final l in newLines) ReceiptLine(name: l.label, qtyAndPrice: '${l.qty.value} × ${m(Money.toMinor(l.variant.price, _exp))}', total: m(Money.toMinor(l.variant.price * l.qty.value, _exp))),
    ];
    final net = exchange ? newTotalMinor - p.creditMinor : -p.creditMinor;
    return ReceiptData(
      businessName: clean(st?.businessName),
      header: clean(st?.receiptHeader),
      address: clean(st?.businessAddress),
      taxId: clean(st?.businessTaxId),
      receiptNumber: number,
      dateText: localDigits(DateFormat('yyyy-MM-dd HH:mm').format(now.toLocal())),
      cashier: clean(c.cashier),
      customer: s.customerName,
      lines: [...fresh, ...returned],
      subtotal: m(exchange ? newTotalMinor : p.creditMinor),
      total: m(net.abs()),
      payments: [
        if (exchange) ReceiptPaymentRow(label: 'Exchange credit'.tr, amount: m(min(p.creditMinor, newTotalMinor)), detail: 'from ${s.serverNumber ?? s.localNumber ?? ''}'),
        if (net > 0) ReceiptPaymentRow(label: 'Cash'.tr, amount: m(net)),
      ],
      refunds: [if (net < 0) ReceiptRefundRow(label: 'Cash refund'.tr, amount: m(-net))],
      totalRefunded: net < 0 ? m(-net) : null,
      banner: exchange ? 'EXCHANGE' : 'RETURN',
      isCopy: false,
      offlineNote: ReceiptData.offlinePendingNote,
    );
  }

  Future<void> printReceipt() async {
    final r = receipt.value;
    if (r == null) return;
    final printer = _printerOverride ?? ThermalPrinterService();
    printNote.value = await printer.printReceipt(receipt: r) ?? 'Sent to the printer.';
  }
}
