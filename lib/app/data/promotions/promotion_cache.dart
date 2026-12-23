import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/promotions/gift_card_tender.dart';
import 'package:solvexo_pos/app/data/promotions/promotion_engine.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// L5 — the till's copy of the store's automatic promotions, kept fresh by a delta sync (tombstones remove deleted ones) and read by the cart
/// with no network. Raw server JSON is stored (so a newer engine can re-read an older cache); parsing happens on load.
class PromotionCache {
  PromotionCache({PosRepository? repository, Future<SharedPreferences> Function()? prefs, Future<String?> Function()? storeId, int Function()? exp})
      : _repo = repository ?? PosRepository(),
        _prefs = prefs ?? SharedPreferences.getInstance,
        _storeId = storeId ?? AppPreferences.getStoreId,
        _exp = exp ?? (() => 2);

  final PosRepository _repo;
  final Future<SharedPreferences> Function() _prefs;
  final Future<String?> Function() _storeId;
  final int Function() _exp;

  static PromotionCache? _shared;
  static PromotionCache get shared => _shared ??= PromotionCache();
  @visibleForTesting
  static set shared(PromotionCache v) => _shared = v;

  /// The promotions the cart may apply, and the store's max-discount policy (percent of the subtotal, null = no limit).
  final RxList<Promotion> promotions = <Promotion>[].obs;
  final Rxn<double> maxDiscountPercent = Rxn<double>();
  Timer? _timer;
  Worker? _link;
  bool _running = false;

  static String _dataKey(String s) => 'promotions_data:$s';
  static String _cursorKey(String s) => 'promotions_cursor:$s';
  static String _policyKey(String s) => 'promotions_policy:$s';

  void start({Duration every = const Duration(minutes: 10)}) {
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => unawaited(refresh()));
    if (Get.isRegistered<ReachabilityService>()) {
      _link?.dispose();
      _link = ever<ServerLink>(Get.find<ReachabilityService>().link, (l) {
        if (l == ServerLink.up) unawaited(refresh());
      });
    }
    unawaited(loadLocal().then((_) => refresh()));
  }

  /// Loads the saved copy (cashier can sell with promotions at once, offline).
  Future<void> loadLocal() async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) return;
    final p = await _prefs();
    final raw = p.getString(_dataKey(sid));
    promotions.assignAll(_parse(raw));
    maxDiscountPercent.value = p.getDouble(_policyKey(sid));
  }

  List<Promotion> _parse(String? raw) {
    if (raw == null) return const [];
    try {
      final out = <Promotion>[];
      for (final e in jsonDecode(raw) as List) {
        try {
          out.add(Promotion.fromJson((e as Map).cast<String, dynamic>(), exp: _exp()));
        } catch (_) {/* one bad row must not hide the rest */}
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Pulls changes since the saved cursor and merges them. Quietly gives up when the server cannot be reached.
  Future<void> refresh() async {
    if (_running) return;
    _running = true;
    try {
      final sid = await _storeId();
      if (sid == null || sid.isEmpty) return;
      unawaited(GiftCardReversals.drain(_repo));
      final p = await _prefs();
      var cursor = p.getString(_cursorKey(sid));
      final byId = <String, Map<String, dynamic>>{};
      final raw = p.getString(_dataKey(sid));
      if (raw != null) {
        try {
          for (final e in jsonDecode(raw) as List) {
            final m = (e as Map).cast<String, dynamic>();
            byId['${m['id']}'] = m;
          }
        } catch (_) {}
      }
      double? policy = p.getDouble(_policyKey(sid));
      for (var page = 0; page < 20; page++) {
        final r = await _repo.promotionsDelta(sid, since: cursor);
        if (r == null) return; // not reachable / not supported: keep what we have
        for (final m in r.items) {
          byId['${m['id']}'] = m;
        }
        for (final id in r.removedIds) {
          byId.remove(id);
        }
        policy = r.maxDiscountPercent;
        final next = r.cursor;
        final more = next != null && next != cursor && r.items.isNotEmpty;
        if (next != null) cursor = next;
        if (!more) break;
      }
      await p.setString(_dataKey(sid), jsonEncode(byId.values.toList()));
      if (cursor != null) await p.setString(_cursorKey(sid), cursor);
      if (policy == null) {
        await p.remove(_policyKey(sid));
      } else {
        await p.setDouble(_policyKey(sid), policy);
      }
      promotions.assignAll(_parse(jsonEncode(byId.values.toList())));
      maxDiscountPercent.value = policy;
    } catch (e) {
      debugPrint('promotion sync: $e');
    } finally {
      _running = false;
    }
  }
}
