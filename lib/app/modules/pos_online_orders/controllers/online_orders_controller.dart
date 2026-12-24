import 'dart:async';

import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/models/pos/online_order_models.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/utils/packing_slip.dart';

/// L3 — the "Online orders" list at the till. Reads the till's own copy ([OnlineOrderSyncService.store]) so it works offline ("as of" the last
/// sync); every change goes through the sync service (queued when offline, sent in order, applied once).
class OnlineOrdersController extends GetxController {
  OnlineOrdersController({OnlineOrderSyncService? sync, PosRepository? repository, ThermalPrinterService? printer, Future<String?> Function()? storeId})
    : _syncOverride = sync,
      _repoOverride = repository,
      _printerOverride = printer,
      _storeId = storeId ?? AppPreferences.getStoreId;

  final OnlineOrderSyncService? _syncOverride;
  final PosRepository? _repoOverride;
  final ThermalPrinterService? _printerOverride;
  final Future<String?> Function() _storeId;

  OnlineOrderSyncService get sync => _syncOverride ?? Get.find<OnlineOrderSyncService>();
  PosRepository get _repo => _repoOverride ?? PosRepository();

  /// `active` (default: everything not finished) or a stage's wire name, or `done`
  final RxString filter = 'active'.obs;
  /// `all` | `pickup` | `local_delivery` | `ship` (courier)
  final RxString typeFilter = 'all'.obs;
  final RxString query = ''.obs;
  final RxList<OnlineOrder> all = <OnlineOrder>[].obs;
  final RxBool loading = true.obs;
  final RxnString message = RxnString();
  final RxBool busy = false.obs;
  Worker? _ver;

  @override
  void onInit() {
    super.onInit();
    _ver = ever<int>(sync.version, (_) => load());
    load();
  }

  @override
  void onClose() {
    _ver?.dispose();
    super.onClose();
  }

  Future<void> load() async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) {
      loading.value = false;
      return;
    }
    all.assignAll(await sync.store.all(sid));
    loading.value = false;
  }

  Future<void> refreshData() async {
    await sync.sync();
    await load();
  }

  List<OnlineOrder> get shown {
    final q = query.value.trim().toLowerCase().replaceFirst('svxo:', '');
    bool matchesFilter(OnlineOrder o) => switch (filter.value) {
      'active' => !o.stage.isFinished,
      'done' => o.stage.isFinished,
      'all' => true,
      final f => o.stage.wire == f,
    };
    final List<OnlineOrder> list = [for (final OnlineOrder o in all) if ((typeFilter.value == 'all' || o.type == typeFilter.value) && matchesFilter(o) && (q.isEmpty || o.orderNumber.toLowerCase().contains(q) || (o.customerName ?? '').toLowerCase().contains(q) || (o.customerPhone ?? '').contains(q))) o];
    // oldest waiting first (the one who has waited longest is served first); finished ones newest first
    list.sort((OnlineOrder a, OnlineOrder b) => filter.value == 'done' ? b.updatedAt.compareTo(a.updatedAt) : (a.createdAt ?? a.updatedAt).compareTo(b.createdAt ?? b.updatedAt));
    return list;
  }

  /// A scanned QR or a typed order number: the till's copy first (works offline), then the server.
  Future<OnlineOrder?> find(String ref) async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) return null;
    final local = await sync.store.byNumber(sid, ref);
    if (local != null) return local;
    final j = await _repo.onlineOrderLookup(sid, ref);
    if (j == null) {
      message.value = 'Order not found. If the till is offline, only orders it has already received can be found.';
      return null;
    }
    final o = OnlineOrder.fromJson(j);
    await sync.store.putOrder(sid, o);
    await load();
    return o;
  }

  Future<({StageResult result, String? message, OnlineOrder? order})> go(OnlineOrder o, OnlineStage stage, {String? collectMethod, String? reason, String? approverToken, Map<String, String>? tracking}) async {
    busy.value = true;
    try {
      final r = await sync.changeStage(o, stage, collectMethod: collectMethod, reason: reason, approverToken: approverToken, tracking: tracking);
      await load();
      return r;
    } finally {
      busy.value = false;
    }
  }

  /// Prints the packing slip through the printer framework. Returns an error message, or null when it printed.
  Future<String?> printPackingSlip(OnlineOrder o, {String? storeName, String? printedBy}) {
    final printer = _printerOverride ?? Get.find<ThermalPrinterService>();
    return printer.printDocument((cols) => packingSlipLines(o, cols, storeName: storeName, printedBy: printedBy));
  }

  /// A return at the till (online only — the server restocks, refunds and records it).
  Future<({bool ok, String? message, OnlineOrder? order})> returnItems(OnlineOrder o, Map<String, int> qtyByItem, {required String refundTo, String? sessionId, String? approverToken, bool restock = true}) async {
    final sid = await _storeId();
    if (sid == null) return (ok: false, message: 'No store is set up on this till.'.tr, order: null);
    busy.value = true;
    try {
      final r = await _repo.returnOnlineOrder(
        sid,
        o.id,
        {
          'items': [for (final e in qtyByItem.entries) if (e.value > 0) {'itemId': e.key, 'qty': e.value}],
          'reasonCode': 'customer_return',
          'refundTo': refundTo,
          'restock': restock,
          'sessionId': ?sessionId,
        },
        requestId: OnlineOrderSyncService.newRequestId(),
        approverToken: approverToken,
      );
      if (r.success) {
        final fresh = r.data == null ? null : OnlineOrder.fromJson(r.data!);
        if (fresh != null) await sync.store.putOrder(sid, fresh);
        await load();
        return (ok: true, message: r.message, order: fresh);
      }
      if (r.connectivityError) return (ok: false, message: 'Returning an online order needs an internet connection: the refund and the stock are done on the server.'.tr, order: null);
      return (ok: false, message: r.message ?? 'The return was refused.'.tr, order: null);
    } finally {
      busy.value = false;
    }
  }
}
