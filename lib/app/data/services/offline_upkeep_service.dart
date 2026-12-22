import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/offline_approval_service.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// L2.3 — what the till does in the background while online so that going offline is safe:
///  1. refreshes the manager-approval verifiers (removing anyone deactivated / demoted / with a new PIN, see [OfflineApprovalService]);
///  2. sends the approvals that covered something with no queue row (a reprint) to the server's audit log;
///  3. refreshes "already returned" for the recent sales kept in the ledger — a small delta (last 30 days), so a return made at ANOTHER till
///     is known here before this till goes offline.
/// Never blocks a sale; every step just gives up quietly when the server cannot be reached.
class OfflineUpkeepService {
  OfflineUpkeepService({required PosRepository repository, OfflineApprovalService? approvals, Future<String?> Function()? storeId, Future<void> Function(String key, Map<int, int> returned)? applyReturned})
      : _repo = repository,
        _approvals = approvals ?? OfflineApprovalService.shared,
        _storeId = storeId ?? AppPreferences.getStoreId,
        _apply = applyReturned;

  final PosRepository _repo;
  final OfflineApprovalService _approvals;
  final Future<String?> Function() _storeId;
  final Future<void> Function(String key, Map<int, int> returned)? _apply;
  bool _running = false;
  Timer? _timer;
  Worker? _link;

  static OfflineUpkeepService? _shared;
  static OfflineUpkeepService get shared => _shared ??= OfflineUpkeepService(repository: PosRepository());

  void start({Duration every = const Duration(minutes: 10)}) {
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => unawaited(tick()));
    if (Get.isRegistered<ReachabilityService>()) {
      _link?.dispose();
      _link = ever<ServerLink>(Get.find<ReachabilityService>().link, (l) {
        if (l == ServerLink.up) unawaited(tick());
      });
    }
    unawaited(tick());
  }

  Future<void> tick() async {
    try {
      final sid = await _storeId();
      if (sid != null && sid.isNotEmpty) await run(sid);
    } catch (e) {
      debugPrint('offline upkeep: $e');
    }
  }

  static String _cursorKey(String storeId) => 'returned_cursor:$storeId';

  Future<void> run(String storeId, {int maxPages = 20}) async {
    if (_running) return;
    _running = true;
    try {
      await _repo.refreshOfflineApprovers(storeId);
      await _flushReports(storeId);
      await refreshReturned(storeId, maxPages: maxPages);
    } finally {
      _running = false;
    }
  }

  Future<void> _flushReports(String storeId) async {
    final reports = await _approvals.pendingReports();
    var sent = 0;
    for (final r in reports) {
      if (!await _repo.reportOfflineApproval(storeId, r)) break;
      sent++;
    }
    if (sent > 0) await _approvals.dropReports(sent);
  }

  /// Applies the server's returned quantities to the ledger; the cursor survives restarts so each pass asks only for what is new.
  Future<void> refreshReturned(String storeId, {int maxPages = 20}) async {
    final prefs = await SharedPreferences.getInstance();
    var cursor = DateTime.tryParse(prefs.getString(_cursorKey(storeId)) ?? '');
    final apply = _apply ?? Get.find<PendingSaleSyncService>().ledgerApplyServerReturned;
    for (var i = 0; i < maxPages; i++) {
      final page = await _repo.returnedSince(storeId, since: cursor);
      if (page == null) return;
      for (final s in page.sales) {
        final key = s['idempotencyKey'] as String?;
        if (key == null || key.isEmpty) continue;
        final by = <int, int>{};
        final list = s['returned'] as List? ?? const [];
        for (var k = 0; k < list.length; k++) {
          final q = (list[k] as num?)?.toInt() ?? 0;
          if (q > 0) by[k] = q;
        }
        if (by.isNotEmpty) await apply(key, by);
      }
      final next = DateTime.tryParse(page.cursor ?? '');
      if (next != null) {
        cursor = next;
        await prefs.setString(_cursorKey(storeId), next.toUtc().toIso8601String());
      }
      if (!page.hasMore) return;
    }
  }
}
