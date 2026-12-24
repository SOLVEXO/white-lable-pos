import 'dart:async';

import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';

/// Thrown when a feature that genuinely needs the server could not reach it in time. [message] is for the cashier, in plain words.
class OnlineRequiredException implements Exception {
  OnlineRequiredException(this.what);
  final String what;
  String get message => '@a0: this needs an internet connection and the server is not answering. Choose another way to pay, or try again in a moment.'.trParams({'a0': what.tr});
  @override
  String toString() => 'OnlineRequiredException($what)';
}

/// L1 — the ONE way online-only tenders (Raast QR, coupon check, store credit, loyalty points) talk to the server: they must answer within
/// [timeout] (default 1.5 s) or the cashier gets a clear message. Nothing here can hang the till, and nothing here is on the Charge path of an
/// ordinary (cash / card) sale.
class OnlineGate {
  OnlineGate._();

  /// Injected in tests; null = use the registered [ReachabilityService] (if any).
  static ReachabilityService? reachabilityOverride;

  static ReachabilityService? get _reach => reachabilityOverride ?? (Get.isRegistered<ReachabilityService>() ? Get.find<ReachabilityService>() : null);

  /// Runs [op] only if the server looks reachable, and gives up after [timeout]. A timeout or a refusal to connect is reported to the circuit
  /// breaker so the whole till flips to local mode immediately.
  static Future<T> run<T>(String what, Future<T> Function() op, {Duration timeout = const Duration(milliseconds: 1500)}) async {
    final reach = _reach;
    if (reach != null && !await reach.ensureReachable(timeout: timeout)) throw OnlineRequiredException(what);
    try {
      final r = await op().timeout(timeout);
      reach?.reportSuccess();
      return r;
    } on TimeoutException {
      reach?.reportFailure();
      throw OnlineRequiredException(what);
    }
  }

  /// true = the server answered a quick check (≤ [timeout]); false = say "needs internet" and stop. For tenders whose real call has its own
  /// (longer) flow, like the Raast screen.
  static Future<bool> available({Duration timeout = const Duration(milliseconds: 1500)}) async {
    final reach = _reach;
    if (reach == null) return true;
    return reach.ensureReachable(timeout: timeout);
  }
}
