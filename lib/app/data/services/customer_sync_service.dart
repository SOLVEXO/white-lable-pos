import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/local/customer_local_store.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// L2.1 — keeps the till's customer copy ([CustomerLocalStore]) current and sends the customers added offline.
///  * [pull]: delta pages from the server (keyset cursor), until there are no more. Safe to call often; it asks only for what changed.
///  * [push]: creates each waiting customer on the server (same phone = the same person: the server answers with the existing one), oldest first.
/// Neither ever blocks a sale: both just return false when the server cannot be reached.
class CustomerSyncService {
  CustomerSyncService({required PosRepository repository, required CustomerLocalStore store, Future<String?> Function()? storeId}) : _repo = repository, _store = store, _storeId = storeId;
  final PosRepository _repo;
  final CustomerLocalStore _store;
  final Future<String?> Function()? _storeId;
  bool _running = false;

  CustomerLocalStore get store => _store;

  /// The till's one instance (the picker, the form and the sale queue all use it).
  static CustomerSyncService? _shared;
  static CustomerSyncService get shared => _shared ??= CustomerSyncService(repository: PosRepository(), store: CustomerLocalStore(), storeId: AppPreferences.getStoreId);
  @visibleForTesting
  static set shared(CustomerSyncService? s) => _shared = s;

  Timer? _timer;
  Worker? _link;

  /// Background upkeep: once now, whenever the server becomes reachable again, and every few minutes. Never throws, never blocks a sale.
  void start({Duration every = const Duration(minutes: 5)}) {
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => unawaited(_tick()));
    if (Get.isRegistered<ReachabilityService>()) {
      _link?.dispose();
      _link = ever<ServerLink>(Get.find<ReachabilityService>().link, (l) {
        if (l == ServerLink.up) unawaited(_tick());
      });
    }
    unawaited(_tick());
  }

  Future<void> _tick() async {
    try {
      final sid = await _storeId?.call();
      if (sid != null && sid.isNotEmpty) await sync(sid);
    } catch (e) {
      debugPrint('customer sync: $e');
    }
  }

  void stop() {
    _timer?.cancel();
    _link?.dispose();
  }

  /// Brings everything up to date: first what waits to be sent, then what changed on the server. True when both reached the server.
  Future<bool> sync(String storeId) async {
    if (_running) return false;
    if (AppPreferences.pinRequired) return false; // PIN-tier route: waits for a PIN session
    _running = true;
    try {
      final pushed = await push(storeId);
      final pulled = await pull(storeId);
      return pushed && pulled;
    } finally {
      _running = false;
    }
  }

  Future<bool> pull(String storeId, {int maxPages = 200}) async {
    var cursor = await _store.cursor(storeId);
    for (var i = 0; i < maxPages; i++) {
      final page = await _repo.customersDelta(storeId, cursor: cursor);
      if (page == null) return false;
      await _store.applyPage(storeId, page.items, cursor: page.nextCursor);
      cursor = page.nextCursor ?? cursor;
      if (!page.hasMore) return true;
    }
    return true;
  }

  Future<bool> push(String storeId) async {
    for (final u in await _store.unsent(storeId)) {
      final r = await _repo.createPosCustomer(storeId, u.fields);
      if (r.success && r.customer != null) {
        await _store.markSent(storeId, u.localId, r.customer!);
        continue;
      }
      if (_repo.lastErrorCode == null) return false; // no answer: still offline, try again later
      await _store.markError(u.localId, r.message ?? 'The server did not accept this customer.');
      debugPrint('customer push refused: ${r.code}');
    }
    return true;
  }

  /// For the sale queue: a customer id as the server knows it (a local id is mapped once that customer has been sent).
  /// null = not sent yet, wait. '' = the server refused that customer for good: the sale goes without the link (it is never held back for it).
  Future<String?> serverId(String id) async {
    if (!CustomerLocalStore.isLocalId(id)) return id;
    final real = await _store.serverIdFor(id);
    if (real != null) return real;
    return await _store.isRejected(id) ? '' : null;
  }

  /// Sends what is waiting, if the store is known — the sale queue calls this right before it replays sales.
  Future<void> pushForCurrentStore() async {
    final sid = await _storeId?.call();
    if (sid != null && sid.isNotEmpty) await push(sid);
  }
}
