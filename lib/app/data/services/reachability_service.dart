import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/network/api_constaints.dart';

/// How the till sees the server right now.
enum ServerLink {
  /// answering fast — online features work
  up,

  /// the last probes failed or were slow: the till works locally, a probe retries later (circuit OPEN)
  local,
}

/// L1 — REAL reachability, not "Wi-Fi is connected". A tiny health ping with a short timeout feeds a circuit breaker:
///  * [failureThreshold] consecutive failed or slow (> [slowAfter]) probes OPEN the circuit → [link] = [ServerLink.local] at once;
///  * while open, the next probe is allowed after [openFor] (it doubles up to [maxOpenFor]); one good probe closes it;
///  * real requests can report into it too ([reportSuccess] / [reportFailure]), so a timed-out sync flips the till to local mode without
///    waiting for the next ping.
/// SELLING never reads this: Charge writes to the device first. It only decides (a) whether an online-only tender may be attempted
/// (fail fast instead of hanging), (b) when the sync engine bothers the server, (c) the calm status chip.
///
/// `Get.put(ReachabilityService(), permanent: true)` in main; the probe is injectable for tests.
class ReachabilityService extends GetxController with WidgetsBindingObserver {
  ReachabilityService({
    Future<bool> Function(Duration timeout)? probe,
    DateTime Function()? clock,
    this.failureThreshold = 2,
    this.slowAfter = const Duration(milliseconds: 1500),
    this.probeTimeout = const Duration(milliseconds: 1500),
    this.openFor = const Duration(seconds: 10),
    this.maxOpenFor = const Duration(seconds: 60),
    this.pingEvery = const Duration(seconds: 20),
  })  : _probe = probe ?? _httpProbe,
        _clock = clock ?? DateTime.now;

  final Future<bool> Function(Duration timeout) _probe;
  final DateTime Function() _clock;
  final int failureThreshold;
  final Duration slowAfter;
  final Duration probeTimeout;
  final Duration openFor;
  final Duration maxOpenFor;
  final Duration pingEvery;

  final Rx<ServerLink> link = ServerLink.up.obs;
  final Rxn<Duration> lastRoundTrip = Rxn<Duration>();
  final Rxn<DateTime> lastReachedAt = Rxn<DateTime>();

  bool get isUp => link.value == ServerLink.up;

  int _consecutiveFailures = 0;
  Duration _currentOpenFor = Duration.zero;
  DateTime? _nextProbeAt;
  Future<bool>? _inFlight;
  Timer? _timer;
  bool _foreground = true;

  static Future<bool> _httpProbe(Duration timeout) async {
    final dio = Dio(BaseOptions(connectTimeout: timeout, receiveTimeout: timeout, sendTimeout: timeout, validateStatus: (s) => s != null && s < 500));
    try {
      final r = await dio.get('${ApiConstants.baseUrl}/health/live');
      return r.statusCode != null && r.statusCode! < 500;
    } catch (_) {
      return false;
    } finally {
      dio.close(force: true);
    }
  }

  /// Starts the periodic ping (and the first probe, in the background).
  void start() {
    WidgetsBinding.instance.addObserver(this);
    _timer?.cancel();
    _timer = Timer.periodic(pingEvery, (_) {
      if (_foreground) unawaited(check());
    });
    unawaited(check());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) unawaited(check(force: true)); // coming back: find out now
  }

  /// One probe, with the breaker rules. Concurrent callers share the same probe. While the circuit is open and its pause has not passed,
  /// returns false at once without touching the network (unless [force]).
  Future<bool> check({bool force = false}) {
    final running = _inFlight;
    if (running != null) return running;
    if (!force && link.value == ServerLink.local && _nextProbeAt != null && _clock().isBefore(_nextProbeAt!)) return Future.value(false);
    final f = _doProbe().whenComplete(() => _inFlight = null);
    _inFlight = f;
    return f;
  }

  Future<bool> _doProbe() async {
    final t0 = _clock();
    bool ok;
    try {
      ok = await _probe(probeTimeout).timeout(probeTimeout + const Duration(milliseconds: 200), onTimeout: () => false);
    } catch (_) {
      ok = false;
    }
    final rtt = _clock().difference(t0);
    lastRoundTrip.value = rtt;
    if (ok && rtt <= slowAfter) {
      reportSuccess();
      return true;
    }
    reportFailure();
    return false;
  }

  /// A real request (or probe) got a prompt answer: close the circuit.
  void reportSuccess() {
    _consecutiveFailures = 0;
    _currentOpenFor = Duration.zero;
    _nextProbeAt = null;
    lastReachedAt.value = _clock();
    link.value = ServerLink.up;
  }

  /// A real request (or probe) failed, timed out or was too slow: after [failureThreshold] in a row the till switches to local mode.
  void reportFailure() {
    _consecutiveFailures++;
    if (_consecutiveFailures >= failureThreshold) {
      _currentOpenFor = _currentOpenFor == Duration.zero ? openFor : Duration(milliseconds: (_currentOpenFor.inMilliseconds * 2).clamp(openFor.inMilliseconds, maxOpenFor.inMilliseconds));
      _nextProbeAt = _clock().add(_currentOpenFor);
      link.value = ServerLink.local;
    }
  }

  /// Fail-fast question for online-only features: "can I reach the server right now?" — answered within [timeout], never hangs.
  Future<bool> ensureReachable({Duration timeout = const Duration(milliseconds: 1500)}) async {
    if (isUp && lastReachedAt.value != null && _clock().difference(lastReachedAt.value!) < const Duration(seconds: 5)) return true; // just heard from it
    return check(force: isUp).timeout(timeout, onTimeout: () => false);
  }

  @override
  void onClose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.onClose();
  }
}
