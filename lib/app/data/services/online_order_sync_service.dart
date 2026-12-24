import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/local/online_order_local_store.dart';
import 'package:solvexo_pos/app/data/models/pos/online_order_models.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// What [OnlineOrderSyncService.changeStage] did.
enum StageResult { sent, queued, needsInternet, refused, notFound }

/// L3 — keeps the till's copy of the store's online orders current and sends the stage changes made at the till.
///  * [pull]: delta pages (keyset cursor). A new order arriving raises [newCount] and [arrivals] (the badge + the in-app notice).
///  * [flush]: queued stage changes, OLDEST FIRST, each with its own `requestId` (the server applies a request once, so a retry or a replay after a lost
///    answer is safe). A definite refusal (the order moved on, was cancelled, needs a manager…) drops that change, keeps the message in [failures] for
///    the person to read, and the next pull restores the server's truth. No connection → stop and try later.
///  * What may be queued offline: preparing, ready, out for delivery, handed over / delivered. What needs the server and fails fast: cancelling.
///    (Creating a delivery order with a payment, and returns / refunds, are separate online-only calls.)
/// Selling and everything else never waits on this.
class OnlineOrderSyncService extends GetxService {
  OnlineOrderSyncService({required PosRepository repository, required OnlineOrderLocalStore store, Future<String?> Function()? storeId})
    : _repo = repository,
      _store = store,
      _storeId = storeId ?? AppPreferences.getStoreId;

  final PosRepository _repo;
  final OnlineOrderLocalStore _store;
  final Future<String?> Function() _storeId;

  OnlineOrderLocalStore get store => _store;
  static OnlineOrderSyncService? get maybe => Get.isRegistered<OnlineOrderSyncService>() ? Get.find<OnlineOrderSyncService>() : null;

  /// orders in stage "new" (the badge)
  final RxInt newCount = 0.obs;

  /// stage changes waiting to be sent
  final RxInt waiting = 0.obs;

  /// bumped each time orders that are new to this till arrive (the in-app notice listens)
  final RxInt arrivals = 0.obs;
  final RxInt lastArrivalCount = 0.obs;
  final Rxn<DateTime> lastSyncedAt = Rxn<DateTime>();
  final RxList<String> failures = <String>[].obs;

  /// bumped whenever the local copy changed (lists reload)
  final RxInt version = 0.obs;

  bool _running = false;
  Timer? _timer;
  Worker? _link;
  Worker? _pin;
  final _seen = <String>{};
  bool _seeded = false;

  static String newRequestId() {
    final r = Random.secure();
    return 'oo-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${List.generate(6, (_) => r.nextInt(36).toRadixString(36)).join()}';
  }

  /// `releaseTwo == true && the server lists it` — an older server (or one not known yet) shows nothing.
  static bool get supported => ServerCapabilities.releaseTwo.value == true && ServerCapabilities.features.contains('onlineOrders');

  void start({Duration every = const Duration(seconds: 60)}) {
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => unawaited(sync()));
    if (Get.isRegistered<ReachabilityService>()) {
      _link?.dispose();
      _link = ever<ServerLink>(Get.find<ReachabilityService>().link, (l) {
        if (l == ServerLink.up) unawaited(sync());
      });
    }
    _pin?.dispose();
    _pin = ever<bool>(AppPreferences.pinUnlockedRx, (u) {
      if (u) unawaited(sync());
    });
    unawaited(refreshCounts());
    unawaited(sync());
  }

  @override
  void onClose() {
    _timer?.cancel();
    _link?.dispose();
    _pin?.dispose();
    super.onClose();
  }

  Future<void> refreshCounts() async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) return;
    newCount.value = await _store.newCount(sid);
    waiting.value = await _store.waitingCount(sid);
    lastSyncedAt.value = await _store.syncedAt(sid);
  }

  /// Everything: send what waits, then bring the copy up to date. Never throws.
  Future<bool> sync() async {
    if (_running || !supported) return false;
    if (AppPreferences.pinRequired) return false; // PIN-tier route: wait for a PIN session instead of a 403 every minute
    _running = true;
    try {
      final sid = await _storeId();
      if (sid == null || sid.isEmpty) return false;
      final sent = await flush(sid);
      final pulled = await pull(sid);
      await refreshCounts();
      return sent && pulled;
    } catch (e) {
      debugPrint('online orders sync: $e');
      return false;
    } finally {
      _running = false;
    }
  }

  Future<bool> pull(String storeId, {int maxPages = 50}) async {
    // The first pull after the server learns "courierOrders" starts over once, so the store's older courier orders arrive too.
    final scope = ServerCapabilities.advertises('courierOrders') ? 'all' : 'own';
    var cursor = await _store.cursor(storeId);
    if (await _store.meta(storeId, 'scope') != scope) {
      if (scope == 'all') cursor = null;
      await _store.setMeta(storeId, 'scope', scope);
      if (scope == 'all') await _store.setMeta(storeId, 'cursor', null);
    }
    final arrived = <String>[];
    for (var i = 0; i < maxPages; i++) {
      final page = await _repo.onlineOrdersDelta(storeId, cursor: cursor);
      if (page == null) return false;
      if (!_seeded && i == 0) {
        // what is already on this till is the backlog, not "new arrivals"
        for (final o in await _store.all(storeId)) {
          _seen.add(o.id);
        }
      }
      for (final j in page.items) {
        final id = '${j['id']}';
        if (j['stage'] == 'new' && _seen.add(id) && _seeded) arrived.add(id);
        _seen.add(id);
      }
      await _store.applyPage(storeId, page.items, cursor: page.nextCursor);
      cursor = page.nextCursor ?? cursor;
      if (page.items.isNotEmpty) version.value++;
      if (!page.hasMore) break;
    }
    _seeded = true;
    if (arrived.isNotEmpty) {
      lastArrivalCount.value = arrived.length;
      arrivals.value++;
    }
    return true;
  }

  /// Sends queued changes in order. True = nothing is left that could still go.
  Future<bool> flush(String storeId) async {
    final q = await _store.queue(storeId);
    for (final c in q.where((x) => x.error == null)) {
      final r = await _repo.onlineOrderStage(storeId, c.orderId, stage: c.stage.wire, requestId: c.requestId, collectMethod: c.collectMethod, reason: c.reason, tracking: c.tracking);
      if (r.success) {
        await _store.removeQueued(c.seq);
        final row = r.data;
        if (row != null && row['id'] != null) await _store.putOrder(storeId, OnlineOrder.fromJson(row));
        version.value++;
      } else if (r.connectivityError || r.retryable) {
        return false; // nothing about the server's answer is known: keep the order of changes, try again later
      } else {
        final msg = 'Order ${c.orderNumber}: ${r.message ?? 'the change to "${c.stage.label}" was refused'}. It stays as the server has it.';
        await _store.failQueued(c.seq, msg);
        failures.add(msg);
      }
    }
    // refused changes are shown once, then dropped; the pull that follows restores the server's truth
    await _store.clearFailed(storeId);
    return true;
  }

  /// Moves an order to [stage]: at once on the till, sent as soon as the server can be reached. Cancelling needs the server and says so.
  Future<({StageResult result, String? message, OnlineOrder? order})> changeStage(OnlineOrder order, OnlineStage stage, {String? collectMethod, String? reason, String? approverToken, Map<String, String>? tracking}) async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) return (result: StageResult.notFound, message: 'No store is set up on this till.'.tr, order: null);
    if (stage == OnlineStage.cancelled) {
      final r = await _repo.onlineOrderStage(sid, order.id, stage: stage.wire, requestId: newRequestId(), reason: reason, approverToken: approverToken);
      if (r.success) {
        final o = r.data == null ? order.withStage(OnlineStage.cancelled) : OnlineOrder.fromJson(r.data!);
        await _store.putOrder(sid, o);
        version.value++;
        await refreshCounts();
        final refund = r.data?['refund'];
        return (result: StageResult.sent, message: refund is Map ? refund['note'] as String? : null, order: o);
      }
      if (r.connectivityError) return (result: StageResult.needsInternet, message: 'Cancelling an order needs an internet connection (the stock is released on the server). Try again when online.'.tr, order: null);
      return (result: StageResult.refused, message: r.message ?? 'The order could not be cancelled.'.tr, order: null);
    }
    final updated = await _store.enqueueStage(sid, order, stage, requestId: newRequestId(), collectMethod: collectMethod, reason: reason, tracking: tracking);
    await refreshCounts();
    version.value++;
    unawaited(sync());
    return (result: StageResult.queued, message: null, order: updated);
  }
}
