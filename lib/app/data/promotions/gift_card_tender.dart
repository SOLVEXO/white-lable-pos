import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';

/// Why a gift-card payment did not go through (what the till says).
enum GiftCardFailure { offline, unsupported, notFound, inactive, insufficient, other }

class GiftCardPayResult {
  const GiftCardPayResult.ok(this.balanceAfter) : failure = null, message = null;
  const GiftCardPayResult.failed(this.failure, [this.message]) : balanceAfter = null;
  final double? balanceAfter;
  final GiftCardFailure? failure;
  final String? message;
  bool get ok => failure == null;
}

/// L5 — a gift card as a tender. ONLINE ONLY (the balance is on the server): offline or on a slow link it fast-fails within [timeout]
/// instead of letting the cashier wait, and the till offers another tender. The sale reference makes a retry safe, and [reverse] gives the
/// money back if the sale itself could not be completed afterwards.
class GiftCardTender {
  GiftCardTender(this._repo, {this.timeout = const Duration(milliseconds: 1500), bool Function()? isOnline}) : _isOnline = isOnline ?? (() => true);
  final PosRepository _repo;
  final Duration timeout;
  final bool Function() _isOnline;

  Future<GiftCardPayResult> pay(String storeId, {required String code, required double amount, required String saleRef}) async {
    if (!ServerCapabilities.advertises('giftCards')) return const GiftCardPayResult.failed(GiftCardFailure.unsupported, 'Gift cards are not available on this server yet.');
    if (!_isOnline()) return const GiftCardPayResult.failed(GiftCardFailure.offline, 'Gift cards need a connection. Choose another way to pay.');
    try {
      final r = await _repo.giftCardRedeem(storeId, code: code, amount: amount, saleRef: saleRef).timeout(timeout + const Duration(seconds: 6));
      if (r.success) return GiftCardPayResult.ok((r.data?['balance'] as num?)?.toDouble());
      if (r.connectivityError) return const GiftCardPayResult.failed(GiftCardFailure.offline, 'Could not reach the server. Choose another way to pay.');
      return GiftCardPayResult.failed(switch (r.code) {
        'GIFT_CARD_NOT_FOUND' => GiftCardFailure.notFound,
        'GIFT_CARD_INACTIVE' => GiftCardFailure.inactive,
        'GIFT_CARD_INSUFFICIENT' => GiftCardFailure.insufficient,
        _ => GiftCardFailure.other,
      }, r.message);
    } catch (_) {
      return const GiftCardPayResult.failed(GiftCardFailure.offline, 'Could not reach the server. Choose another way to pay.');
    }
  }

  Future<bool> reverse(String storeId, String saleRef) async => (await _repo.giftCardReverse(storeId, saleRef: saleRef)).success;
}

/// Reversals that could not reach the server (till went offline right after a failed sale): kept on the device and retried until they go
/// through. The reversal itself is idempotent per sale reference, so a retry can never give the money back twice.
class GiftCardReversals {
  static const _key = 'gift_card_reversals';

  static Future<List<({String storeId, String ref})>> pending() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null) return const [];
    try {
      return [for (final e in jsonDecode(raw) as List) (storeId: '${(e as Map)['s']}', ref: '${e['r']}')];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _save(List<({String storeId, String ref})> l) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode([for (final x in l) {'s': x.storeId, 'r': x.ref}]));
  }

  static Future<void> add(String storeId, String ref) async {
    final l = (await pending()).toList();
    if (l.any((x) => x.ref == ref && x.storeId == storeId)) return;
    l.add((storeId: storeId, ref: ref));
    await _save(l);
  }

  /// Tries every waiting reversal; the ones that still fail stay.
  static Future<void> drain(PosRepository repo) async {
    final l = await pending();
    if (l.isEmpty) return;
    final left = <({String storeId, String ref})>[];
    for (final x in l) {
      try {
        if (!(await repo.giftCardReverse(x.storeId, saleRef: x.ref)).success) left.add(x);
      } catch (_) {
        left.add(x);
      }
    }
    await _save(left);
  }
}
