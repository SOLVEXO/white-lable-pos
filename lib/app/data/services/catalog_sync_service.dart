import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/local/catalog_local_store.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_catalog_admin_models.dart' show PriceBook;
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// L1 — keeps the till's local catalogue ([CatalogLocalStore]) current IN THE BACKGROUND by delta sync (`updatedSince`), so selling never
/// waits for a refresh and works the same with the server fast, slow or down.
///  * the first pass downloads the whole catalogue in pages of 500; every later pass only what changed (names, prices, barcodes, STOCK);
///  * runs at start, on resume, on reconnect, every [every] and right after queued sales reach the server (so the shelf count follows);
///  * a failed or half-finished pass keeps what it has: each page is applied in one transaction and `updatedSince` only moves when the last
///    page of a pass is in;
///  * [revision] ticks whenever rows changed — screens reload from the store, they never block on this.
class CatalogSyncService extends GetxController with WidgetsBindingObserver {
  CatalogSyncService({
    PosRepository? repository,
    CatalogLocalStore? store,
    Future<String?> Function()? currentStoreId,
    Future<Map<String, int>> Function(String storeId)? pendingStockTaken,
    Future<void> Function(String storeId, DateTime passStartedAt)? purgeSettledStock,
    ReachabilityService? reachability,
    this.every = const Duration(minutes: 5),
    this.pageSize = 500,
    DateTime Function()? clock,
  })  : _repo = repository ?? PosRepository(),
        _store = store ?? CatalogLocalStore(),
        _currentStoreId = currentStoreId ?? AppPreferences.getStoreId,
        _pendingStock = pendingStockTaken,
        _purge = purgeSettledStock,
        _reachOverride = reachability,
        _clock = clock ?? DateTime.now;

  final PosRepository _repo;
  final CatalogLocalStore _store;
  final Future<String?> Function() _currentStoreId;
  final Future<Map<String, int>> Function(String storeId)? _pendingStock;
  final Future<void> Function(String storeId, DateTime passStartedAt)? _purge;
  final ReachabilityService? _reachOverride;
  final Duration every;
  final int pageSize;
  final DateTime Function() _clock;

  ReachabilityService? get _reach => _reachOverride ?? (Get.isRegistered<ReachabilityService>() ? Get.find<ReachabilityService>() : null);

  /// Ticks when the local catalogue changed.
  final RxInt revision = 0.obs;
  final RxBool syncing = false.obs;

  /// When a pass last finished with the server (the cache age the UI shows, subtly).
  final Rxn<DateTime> lastSyncedAt = Rxn<DateTime>();
  bool _running = false;
  Timer? _timer;
  Worker? _linkWorker;

  CatalogLocalStore get store => _store;

  Future<void> start() async {
    WidgetsBinding.instance.addObserver(this);
    if (every > Duration.zero) _timer = Timer.periodic(every, (_) => unawaited(sync()));
    final r = _reach;
    if (r != null) {
      _linkWorker = ever<ServerLink>(r.link, (l) {
        if (l == ServerLink.up) unawaited(sync());
      });
    }
    final sid = await _currentStoreId();
    if (sid != null) {
      final at = await _store.meta(sid, 'syncedAt');
      lastSyncedAt.value = at == null ? null : DateTime.tryParse(at);
    }
    unawaited(sync());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(sync());
  }

  /// true once the local catalogue holds a complete first pass for [storeId] — only then does the till sell from it instead of the server.
  Future<bool> isReady(String storeId) async => (await _store.meta(storeId, 'updatedSince')) != null && await _store.productCount(storeId) > 0;

  Future<Map<String, int>> _taken(String storeId) async => _pendingStock == null ? const {} : await _pendingStock(storeId);

  Future<List<PosProductModel>> loadAll(String storeId) async => _store.loadAll(storeId, stockTaken: await _taken(storeId));
  Future<List<PosProductModel>> loadByProductIds(String storeId, Iterable<String> ids) async => _store.loadByProductIds(storeId, ids, stockTaken: await _taken(storeId));
  Future<PosProductModel?> findByCode(String storeId, String code) async => _store.findByCode(storeId, code, stockTaken: await _taken(storeId));

  /// One delta pass. Safe to call from anywhere, any number of times (one pass at a time). Never throws; a failure leaves the cache as it was.
  Future<void> sync() async {
    if (_running) return;
    final storeId = await _currentStoreId();
    if (storeId == null || storeId.isEmpty) return;
    final reach = _reach;
    if (reach != null && !reach.isUp && !await reach.check()) return; // server not answering: sell from what we have
    _running = true;
    syncing.value = true;
    final startedAt = _clock();
    try {
      final sinceRaw = await _store.meta(storeId, 'updatedSince');
      final since = sinceRaw == null ? null : DateTime.tryParse(sinceRaw);
      String? cursor;
      DateTime? nextSince;
      var changed = 0;
      for (var guard = 0; guard < 400; guard++) {
        final page = await _repo.getCatalogDelta(storeId, updatedSince: since, cursor: cursor, limit: pageSize);
        if (page == null) {
          // a null page is any failure (a parse problem, a 4xx/5xx on this one route, no connection): only a REAL probe says whether the server is
          // unreachable, so one bad answer never flips the status pill to "Offline" while the server is up
          if (reach != null) await reach.check(force: true);
          if (changed > 0) revision.value++;
          return; // keep what we have; try again next time
        }
        reach?.reportSuccess();
        nextSince ??= page.serverTime;
        changed += await _store.applyPage(storeId, page);
        if (!page.more || page.nextCursor == null) break;
        cursor = page.nextCursor;
      }
      if (nextSince != null) await _store.setMeta(storeId, 'updatedSince', nextSince.toUtc().toIso8601String());
      lastSyncedAt.value = _clock();
      await _store.setMeta(storeId, 'syncedAt', lastSyncedAt.value!.toIso8601String());
      await _purge?.call(storeId, startedAt);
      if (changed > 0) revision.value++;
      await _syncPricing(storeId, reach);
    } catch (e) {
      debugPrint('catalog sync: $e');
    } finally {
      _running = false;
      syncing.value = false;
    }
  }

  /// L1.1: price books and customer → book assignments, same delta idea (own `pricingSince`). Only when the backend says it has the feed; an older
  /// backend keeps the old full price-book refresh the sale screen already does. A failure keeps what is there.
  Future<void> _syncPricing(String storeId, ReachabilityService? reach) async {
    if (!pricingFeedAvailable) return;
    if (AppPreferences.pinRequired) return; // PIN-tier route: waits for a PIN session
    try {
      final sinceRaw = await _store.meta(storeId, 'pricingSince');
      final since = sinceRaw == null ? null : DateTime.tryParse(sinceRaw);
      String? cursor;
      DateTime? nextSince;
      var changed = 0;
      for (var guard = 0; guard < 200; guard++) {
        final page = await _repo.getPricingDelta(storeId, updatedSince: since, cursor: cursor);
        if (page == null) {
          if (changed > 0) pricingRevision.value++;
          return;
        }
        nextSince ??= page.serverTime;
        changed += await _store.applyPricing(storeId, page);
        if (!page.more || page.nextCursor == null) break;
        cursor = page.nextCursor;
      }
      if (nextSince != null) await _store.setMeta(storeId, 'pricingSince', nextSince.toUtc().toIso8601String());
      if (changed > 0) pricingRevision.value++;
    } catch (e) {
      debugPrint('pricing sync: $e');
    }
  }

  /// Backend has the pricing feed (tests can force it).
  bool Function() pricingFeedAvailableProbe = () => ServerCapabilities.releaseTwo.value == true && ServerCapabilities.features.contains('pricingSync');
  bool get pricingFeedAvailable => pricingFeedAvailableProbe();

  /// Ticks when price books / assignments changed.
  final RxInt pricingRevision = 0.obs;

  Future<List<PriceBook>> loadBooks(String storeId) => _store.loadBooks(storeId);
  Future<String?> customerBookId(String storeId, String customerId) => _store.customerBookId(storeId, customerId);

  /// Forget everything about [storeId] (store switch / sign-out of a store) — the next pass starts from a full snapshot.
  Future<void> reset(String storeId) => _store.clear(storeId);

  /// The default wiring used by main.dart (stock deductions and their purge come from the sale queue).
  static CatalogSyncService wired({PendingSaleSyncService? sales, PendingSaleLocalStore? salesStore}) {
    final svc = sales ?? (Get.isRegistered<PendingSaleSyncService>() ? Get.find<PendingSaleSyncService>() : null);
    return CatalogSyncService(
      pendingStockTaken: svc == null ? null : (sid) => svc.pendingStockTaken(sid),
      purgeSettledStock: svc == null ? null : (sid, at) => svc.purgeSettledStock(at),
    );
  }

  @override
  void onClose() {
    _timer?.cancel();
    _linkWorker?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.onClose();
  }
}

/// Stock just changed on the server (a count, a receive, an adjustment): pull the delta now so the Sell grid shows the new numbers
/// instead of the old ones until the next background pass. Never throws, never waits.
void refreshSellCatalogAfterStockChange() {
  try {
    if (Get.isRegistered<CatalogSyncService>()) unawaited(Get.find<CatalogSyncService>().sync());
  } catch (_) {}
}
