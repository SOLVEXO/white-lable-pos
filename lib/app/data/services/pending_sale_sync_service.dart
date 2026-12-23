import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';
import 'package:solvexo_pos/utils/sale_ledger.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/network_status_service.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// Drains the on-device queue of sales that could not reach the server.
///
///  * **FIFO per session, one in flight at a time.** Oldest first; a sale that hits a retryable error stops its
///    session's turn (its backoff gates the later ones), other sessions continue.
///  * **Exponential backoff** per sale (5s, 10s, 20s … capped at 15 min), reset by a manager's Retry. Resumes on
///    reconnect, when the app returns to the foreground, and on a scheduled retry — never a tight loop.
///  * **Nothing is dropped.** A definite server "no" (sale too old, outside its session, plan not active when it was
///    made …) turns the row `failed` with the server's reason — it waits in the Needs-attention list for a manager to
///    retry or discard (with a reason, which is recorded in the server's audit log). A retryable error (no network,
///    timeout, 5xx, "still in progress") just keeps it pending.
///  * Every replay carries the sale's ORIGINAL idempotency key, `clientCreatedAt`, `settingsVersion` and `sessionId`,
///    so a replay after a crash or timeout can never create a second sale.
///  * Rows belong to a store; only the store currently signed in is synced, and sign-out never deletes rows.
class PendingSaleSyncService extends GetxController with WidgetsBindingObserver {
  PendingSaleSyncService({
    PosRepository? posRepository,
    PendingSaleLocalStore? localStore,
    Future<String?> Function()? currentStoreId,
    DateTime Function()? clock,
    this.persistLastSync = true,
    bool Function()? hasCredentials,
    Future<String?> Function()? currentDeviceId,
    this.batchSize = 1,
    this.onSalesSynced,
    this.beforeReplay,
    this.customerIdMapper,
    this.periodicEvery = Duration.zero,
    ReachabilityService? reachability,
  })  : _currentDeviceId = currentDeviceId ?? (() async => (await AppPreferences.getDeviceRegistration()).deviceId),
        _posRepo = posRepository ?? PosRepository(),
        _store = localStore ?? PendingSaleLocalStore(),
        _currentStoreId = currentStoreId ?? AppPreferences.getStoreId,
        _clock = clock ?? DateTime.now,
        _hasCredentials = hasCredentials ?? (() => true),
        _reachOverride = reachability;

  final PosRepository _posRepo;
  final PendingSaleLocalStore _store;
  final Future<String?> Function() _currentStoreId;
  final Future<String?> Function() _currentDeviceId;
  final DateTime Function() _clock;
  final bool persistLastSync;

  /// L1: sales sent per request when the backend has `POST sales/batch` (1 = always one by one). main.dart passes 25.
  final int batchSize;

  /// Called (once per pass) after at least one queued sale reached the server — main.dart points it at the catalogue sync.
  final Future<void> Function()? onSalesSynced;

  /// L2.1: run right before queued sales are replayed — main.dart sends the customers added offline here, so a sale never reaches the server
  /// before the customer it names.
  final Future<void> Function()? beforeReplay;

  /// L2.1: turns a customer id made on this till (`local:…`) into the server's id; null while that customer has not been sent yet (the sale waits).
  final Future<String?> Function(String localId)? customerIdMapper;

  /// L1: a safety-net timer that also drains the queue (Duration.zero = off; main.dart passes 60 s).
  final Duration periodicEvery;
  final ReachabilityService? _reachOverride;
  ReachabilityService? get _reach => _reachOverride ?? (Get.isRegistered<ReachabilityService>() ? Get.find<ReachabilityService>() : null);
  bool _batchUnsupported = false;
  bool _anySynced = false;
  Timer? _periodic;

  /// False while the device has no usable credential (revoked / not set up): the queue just waits — nothing is sent, nothing
  /// is dropped — and drains once the owner registers the device again.
  final bool Function() _hasCredentials;

  /// Waiting to be sent (includes ones backing off).
  final RxInt pendingCount = 0.obs;

  /// Rejected by the server — needs a manager (retry / discard).
  final RxInt failedCount = 0.obs;

  /// pending + failed: everything that still blocks closing the shift / signing out.
  final RxInt unresolvedCount = 0.obs;

  /// Every queued row (newest data after each change) — what the Needs-attention screen shows.
  final RxList<PendingSaleRecord> items = <PendingSaleRecord>[].obs;

  final RxBool isSyncing = false.obs;
  final Rxn<DateTime> lastSuccessfulSync = Rxn<DateTime>();

  /// When the oldest waiting sale was queued (null = nothing waiting): the "synced within 72 h" warning and the status chip read it.
  final Rxn<DateTime> oldestPendingAt = Rxn<DateTime>();

  /// True for a few seconds after the last waiting sale went through (the status pill says "All synced" then goes quiet).
  final RxBool justSynced = false.obs;
  Timer? _justSyncedTimer;

  Worker? _onlineWorker;
  Timer? _retryTimer;
  bool _syncing = false;

  static const _lastSyncKey = 'pos_last_successful_sync';

  /// 5s, 10s, 20s … capped at 15 minutes.
  static Duration backoff(int attempts) {
    final secs = 5 * (1 << (attempts.clamp(0, 10)));
    return Duration(seconds: secs > 900 ? 900 : secs);
  }

  Future<void> init() async {
    await refreshCounts();
    if (persistLastSync) {
      final raw = await AppPreferences.getString(_lastSyncKey);
      lastSuccessfulSync.value = raw == null ? null : DateTime.tryParse(raw);
    }
    WidgetsBinding.instance.addObserver(this);
    if (periodicEvery > Duration.zero) _periodic = Timer.periodic(periodicEvery, (_) => unawaited(syncNow()));
    if (Get.isRegistered<NetworkStatusService>()) {
      final net = Get.find<NetworkStatusService>();
      _onlineWorker = ever<bool>(net.isOnline, (online) {
        if (online) syncNow();
      });
      if (net.isOnline.value) unawaited(syncNow());
    } else {
      unawaited(syncNow());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(syncNow());
  }

  Future<void> enqueue(String id, Map<String, dynamic> payload, {String? employeeToken}) async {
    await _store.enqueue(id, payload, employeeToken: employeeToken, deviceShort: await _currentDeviceId());
    await refreshCounts();
  }

  /// L2.3: [enqueue] plus the sale's ledger entry in the same transaction (a sale queued after a lost connection mid-request).
  Future<void> enqueueWithLedger(String id, Map<String, dynamic> payload, {String? employeeToken, required LedgerSale ledger}) async {
    await _store.enqueue(id, payload, employeeToken: employeeToken, deviceShort: await _currentDeviceId(), ledger: ledger);
    await refreshCounts();
  }

  /// L1 write-ahead (see [PendingSaleLocalStore.enqueueLocalSale]): sale + receipt + stock effect in one transaction, then the sync engine is
  /// kicked in the background. Returns as soon as the data is safely on the device.
  Future<({String number, bool created})> enqueueLocalSale(
    Map<String, dynamic> payload, {
    required ReceiptData Function(String number) buildReceipt,
    Map<String, int> stockTaken = const {},
    String? employeeToken,
    String? registerPrefix,
    LedgerSale? ledger,
    (String, LedgerReturn)? ledgerReturn,
  }) async {
    final key = payload['idempotencyKey'] as String;
    final r = await _store.enqueueLocalSale(key, payload, ledger: ledger, ledgerReturn: ledgerReturn, employeeToken: employeeToken, deviceShort: await _currentDeviceId(), registerPrefix: registerPrefix == null ? null : '$registerPrefix${PendingSaleLocalStore.deviceCodeOf(await _currentDeviceId())}', buildReceipt: buildReceipt, stockTaken: stockTaken);
    pendingCount.value = pendingCount.value + (r.created ? 1 : 0);
    unresolvedCount.value = pendingCount.value + failedCount.value;
    oldestPendingAt.value ??= DateTime.now();
    unawaited(Future.microtask(() async {
      await _countsOnly();
      await syncNow(); // right after each sale (the breaker keeps it quiet when the server is not answering)
    }));
    return r;
  }

  // ── L2.2: the on-device sale ledger ──
  Future<void> ledgerPut(LedgerSale e) => _store.ledgerPut(e);
  Future<LedgerSale?> ledgerByKey(String key) => _store.ledgerByKey(key);
  Future<List<LedgerSale>> ledgerFind(String storeId, String text) => _store.ledgerFind(storeId, text);
  Future<void> ledgerApplyServerReturned(String saleKey, Map<int, int> by) => _store.ledgerApplyServerReturned(saleKey, by);
  Future<void> ledgerRecordReturn(String saleKey, LedgerReturn r) => _store.ledgerRecordReturn(saleKey, r);
  Future<int> ledgerPrune(String storeId, {int keepDays = 30}) => _store.ledgerPrune(storeId, now: _clock(), keepDays: keepDays);

  Future<Map<String, int>> pendingStockTaken(String storeId) => _store.pendingStockTaken(storeId);

  /// A catalogue pass that started at [passStartedAt] is in: the deductions of sales settled before it are now part of the server's stock.
  Future<void> purgeSettledStock(DateTime passStartedAt) => _store.purgeSettledStock(catalogPassStartedAt: passStartedAt);

  Future<void> notePriceDifference(String key, int differenceMinor) => _store.notePriceDifference(key, differenceMinor);

  /// The provisional receipt number a queued sale was given (null if unknown). Never sent to the server.
  Future<String?> provisionalNumberFor(String key) async => (await _store.getById(key))?.provisionalNumber ?? (await _store.receiptByKey(key))?.provisionalNumber;

  Future<void> saveOfflineReceipt(String key, ReceiptData receipt) => _store.saveReceiptSnapshot(key, receipt);

  /// The server accepted (or already had) the sale: remember its real receipt number against the provisional one.
  Future<void> noteSynced(String key, {required String realNumber, String? saleId}) async {
    if (realNumber.isEmpty) return;
    await _store.noteSynced(key, realNumber: realNumber, saleId: saleId);
  }

  Future<OfflineReceiptRecord?> offlineReceiptFor(String key) => _store.receiptByKey(key);
  Future<OfflineReceiptRecord?> offlineReceiptForSale(String realNumberOrSaleId) => _store.receiptByRealNumber(realNumberOrSaleId);

  /// One sync attempt shortly from now (replaces a pending one) — for a sale queued while the device is *online*
  /// (timeout / 5xx), where no reconnect event will ever fire.
  void scheduleSync({Duration delay = const Duration(seconds: 5)}) {
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () => unawaited(syncNow()));
  }

  Future<List<PendingSaleRecord>> records() => _store.getAll();

  /// Unresolved (pending + failed) sales of one session — what must be resolved before that shift can close.
  Future<int> unresolvedForSession(String sessionId) => _store.countUnresolved(sessionId: sessionId);

  /// Anything unresolved at all (any session) for the signed-in store — what blocks sign-out.
  Future<int> unresolvedForStore() async => _store.countUnresolved(storeId: await _currentStoreId());

  /// The three counts and the oldest waiting time — cheap (COUNT / MIN queries), safe after every sale. Never reads or decrypts a sale.
  Future<void> _countsOnly() async {
    final before = pendingCount.value;
    pendingCount.value = await _store.countPending();
    if (before > 0 && pendingCount.value == 0) {
      justSynced.value = true;
      _justSyncedTimer?.cancel();
      _justSyncedTimer = Timer(const Duration(seconds: 4), () => justSynced.value = false);
    }
    failedCount.value = await _store.countFailed();
    unresolvedCount.value = pendingCount.value + failedCount.value;
    oldestPendingAt.value = pendingCount.value == 0 ? null : await _store.oldestPendingAt();
  }

  /// Counts, plus the rows a person must look at (failed / discarding) and the oldest waiting few — what the Needs-attention list shows.
  /// A queue of thousands is never loaded whole: [PendingSaleLocalStore.attentionRows] reads at most 50 waiting rows.
  Future<void> refreshCounts() async {
    await _countsOnly();
    items.assignAll(await _store.attentionRows());
  }

  /// Manager pressed Retry on a failed (or backing-off) sale: try again right now.
  Future<void> retry(String id) async {
    await _store.resetForRetry(id);
    await refreshCounts();
    unawaited(syncNow());
  }

  /// A manager gives up on a sale. The caller must have checked the manager role and collected a [reason]. The row
  /// stays on the device as `discarding` until the discard is written to the server's audit log, then it is removed.
  Future<void> discard(String id, {required String reason, required String managerEmployeeId, String? managerToken}) async {
    if (reason.trim().length < 3) throw ArgumentError('A reason is required to discard an unsynced sale.');
    await _store.markDiscarding(id, reason: reason.trim(), discardedBy: managerEmployeeId, managerToken: managerToken);
    await refreshCounts();
    unawaited(syncNow());
  }

  /// Sends everything that is due. Safe to call from anywhere, any number of times (a mutex keeps it to one pass).
  /// With [ignoreBackoff] (tests, manual "sync now") rows backing off are tried immediately.
  ///
  /// L1: oldest first (FIFO per session — a row that is backing off holds back the later rows of ITS session, other sessions go on), in
  /// batches of [batchSize] when the backend has `POST sales/batch`, one by one otherwise. Only the rows being sent are read and decrypted;
  /// the rest of a 2000-sale queue is never loaded. When the circuit breaker says the server is not answering, nothing is sent (the next probe
  /// or timer wakes it) — selling never depended on this anyway.
  Future<void> syncNow({bool ignoreBackoff = false}) async {
    if (_syncing || !_hasCredentials()) return;
    final reach = _reach;
    if (reach != null && !ignoreBackoff && !reach.isUp && !await reach.check()) {
      if (pendingCount.value > 0) scheduleSync(delay: const Duration(seconds: 30));
      return;
    }
    _syncing = true;
    isSyncing.value = true;
    var anyBackingOff = false;
    try {
      final storeId = await _currentStoreId();
      if (storeId != null) unawaited(_store.ledgerPrune(storeId, now: _clock()).then((_) {}, onError: (_) {})); // the ledger keeps to the return window

      // 1) record manager discards in the audit log (they need the network, nothing else about them does)
      final discards = (await _store.discardingRows()).where((r) => storeId == null || r.storeId == storeId).toList();
      for (final d in discards) {
        final res = await _posRepo.recordOfflineDiscard(
          storeId: d.storeId,
          idempotencyKey: d.id,
          reason: d.discardReason ?? '',
          summary: {'madeAt': d.madeAt.toIso8601String(), 'total': d.deviceTotal, 'items': d.summary, 'sessionId': d.sessionId, 'discardedBy': d.discardedBy},
          employeeToken: d.employeeToken,
        );
        if (res.recorded) {
          await _store.remove(d.id);
        } else if (res.alreadySynced) {
          // The sale actually reached the server (a replay succeeded after the manager decided) — it is a real
          // sale now, so the discard is moot: put it back as pending so the next pass confirms it.
          await _store.resetForRetry(d.id);
        } else if (res.connectivityError) {
          break;
        }
      }

      // 2) replay sales — oldest first, batched
      try {
        await beforeReplay?.call();
      } catch (_) {/* customers are never a reason to hold the sales back */}
      var offline = false;
      final seen = <String>{};
      while (!offline) {
        final due = await _store.dueBatch(now: ignoreBackoff ? DateTime(9999) : _clock(), storeId: storeId, limit: ignoreBackoff ? 100000 : batchSize);
        final fresh = <PendingSaleRecord>[];
        for (final r in due.where((r) => seen.add(r.id))) {
          if (await _customerReady(r)) fresh.add(r);
        }
        if (fresh.isEmpty) break;
        // an exchange row is replayed alone and in order (its original must already be on the server): a pass that contains one goes row by row
        if (batchSize > 1 && !_batchUnsupported && fresh.length > 1 && _backendHasBatch() && !fresh.any((r) => _isExchange(r) || _isReturn(r))) {
          final out = await _sendBatch(fresh);
          if (out == _BatchOutcome.offline) offline = true;
          if (out == _BatchOutcome.backoff) anyBackingOff = true;
          if (out != _BatchOutcome.unsupported) {
            await _countsOnly();
            continue;
          }
          _batchUnsupported = true; // older backend: one by one from now on
        }
        for (final record in fresh) {
          final r = await _sendOne(record);
          if (r == _BatchOutcome.offline) {
            offline = true;
            anyBackingOff = true;
            break;
          }
          if (r == _BatchOutcome.backoff) anyBackingOff = true;
        }
        await _countsOnly();
      }
    } finally {
      _syncing = false;
      isSyncing.value = false;
      await refreshCounts();
      if (_anySynced) {
        _anySynced = false;
        unawaited(onSalesSynced?.call()); // the server's stock now includes them: let the catalogue pass pick it up
      }
      if (anyBackingOff && unresolvedCount.value > 0) {
        // wake up for the earliest backoff instead of polling
        scheduleSync(delay: const Duration(seconds: 30));
      }
    }
  }

  /// The queue payload of an exchange: the new sale's offline body plus the exchange step.
  static Map<String, dynamic> exchangePayload(Map<String, dynamic> saleBody, String originalKey, Map<String, dynamic> returnBody) =>
      {...saleBody, 'offline': true, 'exchange': {'originalKey': originalKey, 'return': returnBody}};

  /// A sale that names a customer made on this till is sent only once the server knows that customer: its id is rewritten to the server's.
  /// Not known yet → the row waits (a short backoff, never a failure) and the rows behind it go on.
  Future<bool> _customerReady(PendingSaleRecord r) async {
    final id = r.payload['customerId'];
    if (id is! String || !id.startsWith('local:') || customerIdMapper == null) return true;
    final real = await customerIdMapper!(id);
    if (real == null) {
      await _store.recordAttempt(r.id, attempts: r.attempts + 1, nextAttemptAt: _clock().add(backoff(r.attempts)), errorMessage: 'Waiting for the customer to reach the server');
      return false;
    }
    if (real.isEmpty) {
      r.payload.remove('customerId'); // the customer was refused for good: the sale (the money) still goes, under the name on it
    } else {
      r.payload['customerId'] = real;
    }
    return true;
  }

  static bool _isExchange(PendingSaleRecord r) => r.payload['exchange'] is Map;
  static bool _isReturn(PendingSaleRecord r) => r.payload['return'] is Map;

  /// L2.2: queue a return made without the server. The payload is only the envelope (store, session, key, time) + `return: {originalKey, body}`.
  Future<({String number, bool created})> enqueueReturn({
    required Map<String, dynamic> envelope,
    required String originalKey,
    required Map<String, dynamic> returnBody,
    required ReceiptData Function(String number) buildReceipt,
    (String, LedgerReturn)? ledgerReturn,
    Map<String, int> stockTaken = const {},
    String? employeeToken,
    String? registerPrefix,
  }) {
    return enqueueLocalSale(
      {...envelope, 'offline': true, 'return': {'originalKey': originalKey, 'body': returnBody}},
      ledgerReturn: ledgerReturn,
      stockTaken: stockTaken,
      buildReceipt: buildReceipt,
      employeeToken: employeeToken,
      registerPrefix: registerPrefix,
    );
  }

  /// L2.1: queue an exchange made without the server — the new sale (its receipt, its stock effect) and the exchange step in ONE transaction, replayed
  /// after the original sale, idempotently. [saleBody] is the new sale's offline payload; [returnBody] the return leg (items by `lineIndex`).
  Future<({String number, bool created})> enqueueExchange({
    required Map<String, dynamic> saleBody,
    required String originalKey,
    required Map<String, dynamic> returnBody,
    required ReceiptData Function(String number) buildReceipt,
    Map<String, int> stockTaken = const {},
    String? employeeToken,
    String? registerPrefix,
    LedgerSale? ledger,
    (String, LedgerReturn)? ledgerReturn,
  }) {
    return enqueueLocalSale(
      exchangePayload(saleBody, originalKey, returnBody),
      ledger: ledger,
      ledgerReturn: ledgerReturn,
      buildReceipt: buildReceipt,
      stockTaken: stockTaken,
      employeeToken: employeeToken,
      registerPrefix: registerPrefix,
    );
  }

  bool _backendHasBatch() => ServerCapabilities.releaseTwo.value == true && ServerCapabilities.features.contains('salesBatch');

  Future<_BatchOutcome> _sendOne(PendingSaleRecord record) async {
    final result = _isReturn(record)
        ? await _posRepo.submitRawReturn(record.payload, employeeToken: record.employeeToken)
        : _isExchange(record)
            ? await _posRepo.submitRawExchange(record.payload, employeeToken: record.employeeToken)
            : await _posRepo.submitRawSale(record.payload, employeeToken: record.employeeToken);
    return _apply(record, success: result.success, connectivityError: result.connectivityError, retryable: result.retryable, message: result.message, code: result.code);
  }

  Future<_BatchOutcome> _sendBatch(List<PendingSaleRecord> records) async {
    final sales = <({String key, Map<String, dynamic> payload, String? employeeToken, String? provisional})>[];
    for (final r in records) {
      sales.add((key: r.id, payload: r.payload, employeeToken: r.employeeToken, provisional: r.provisionalNumber));
    }
    final res = await _posRepo.submitRawSalesBatch(sales);
    if (res.unsupported) return _BatchOutcome.unsupported;
    if (res.results.length != records.length) {
      // transport-level failure (or an unreadable answer) for the whole batch: every row is retried later under its own key
      for (final r in records) {
        await _apply(r, success: false, connectivityError: res.connectivityError, retryable: true, message: res.message, code: null);
      }
      return res.connectivityError ? _BatchOutcome.offline : _BatchOutcome.backoff;
    }
    var out = _BatchOutcome.ok;
    for (var i = 0; i < records.length; i++) {
      final o = res.results[i];
      final r = await _apply(records[i], success: o.success, connectivityError: false, retryable: o.retryable, message: o.message, code: o.code);
      if (r == _BatchOutcome.backoff) out = _BatchOutcome.backoff;
    }
    return out;
  }

  /// What a server answer does to one queued sale: removed when accepted, parked for a person on a definite "no", otherwise kept with a backoff.
  Future<_BatchOutcome> _apply(PendingSaleRecord record, {required bool success, required bool connectivityError, required bool retryable, String? message, String? code}) async {
    if (success) {
      await _store.remove(record.id);
      _anySynced = true;
      _reach?.reportSuccess();
      lastSuccessfulSync.value = _clock();
      if (persistLastSync) await AppPreferences.setString(_lastSyncKey, lastSuccessfulSync.value!.toIso8601String());
      return _BatchOutcome.ok;
    }
    if (connectivityError) {
      _reach?.reportFailure();
      await _store.recordAttempt(record.id, attempts: record.attempts + 1, nextAttemptAt: _clock().add(backoff(record.attempts)), errorMessage: message);
      return _BatchOutcome.offline;
    }
    if (retryable) {
      await _store.recordAttempt(record.id, attempts: record.attempts + 1, nextAttemptAt: _clock().add(backoff(record.attempts)), errorMessage: message);
      return _BatchOutcome.backoff;
    }
    // A definite rejection: keep the sale, show the reason, wait for a manager.
    await _store.markFailed(record.id, message ?? 'The server rejected this sale.', errorCode: code);
    return _BatchOutcome.failed;
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    _retryTimer?.cancel();
    _periodic?.cancel();
    _justSyncedTimer?.cancel();
    _onlineWorker?.dispose();
    super.onClose();
  }
}

enum _BatchOutcome { ok, failed, backoff, offline, unsupported }
