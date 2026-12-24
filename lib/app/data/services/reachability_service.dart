import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/network/api_constaints.dart';
import 'package:solvexo_pos/app/network/net_log.dart';

/// How the till sees the server right now.
enum ServerLink {
  /// answering fast — online features work
  up,

  /// the last probes failed or were slow: the till works locally, a probe retries later (circuit OPEN)
  local,
}

/// L1 — REAL reachability, not "Wi-Fi is connected". A tiny health ping with a short timeout feeds a circuit breaker:
///  * ANY answer within the (adaptive) timeout is "reachable" — however slow: a 2–4 s round trip on a mobile network is a working network, not an
///    outage. 4xx counts as reachable (the server answered); only no answer / a timeout / a 5xx is "down";
///  * failures are weighed: a failure that comes back at once (no route, DNS, refused — real offline) counts double, a timeout counts once, and
///    [failureThreshold] weight in a row OPEN the circuit → [link] = [ServerLink.local]. So real offline is seen after 2 probes, a flaky or slow
///    link needs 3 timeouts;
///  * while open, the next probe is allowed after [openFor] (3 s, doubling to [maxOpenFor]); one answer closes it; a connectivity change
///    (Wi-Fi/mobile on/off) and coming back to the foreground probe at once;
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
    this.failureThreshold = 3,
    this.slowAfter = const Duration(milliseconds: 1500),
    this.probeTimeout = const Duration(seconds: 4),
    this.maxProbeTimeout = const Duration(seconds: 8),
    this.fastFailBelow = const Duration(seconds: 1),
    this.openFor = const Duration(seconds: 3),
    this.maxOpenFor = const Duration(seconds: 15),
    this.pingEvery = const Duration(seconds: 20),
    this.connectivityChanges,
  })  : _probe = probe ?? _httpProbe,
        _clock = clock ?? DateTime.now;

  final Future<bool> Function(Duration timeout) _probe;
  final DateTime Function() _clock;
  final int failureThreshold;

  /// an answer slower than this is still "up", but [isSlow] says so (for a calm "slow connection" hint)
  final Duration slowAfter;

  /// the starting probe timeout; it adapts to the link (3 × the recent median round trip, never below this nor above [maxProbeTimeout])
  final Duration probeTimeout;
  final Duration maxProbeTimeout;

  /// a failure that returns faster than this (no route / DNS / refused) is real offline: it counts double
  final Duration fastFailBelow;

  /// fires when Wi-Fi / mobile data comes or goes (connectivity_plus in the app); a probe follows at once
  final Stream<void>? connectivityChanges;
  final Duration openFor;
  final Duration maxOpenFor;
  final Duration pingEvery;

  final Rx<ServerLink> link = ServerLink.up.obs;
  final Rxn<Duration> lastRoundTrip = Rxn<Duration>();
  final Rxn<DateTime> lastReachedAt = Rxn<DateTime>();

  bool get isUp => link.value == ServerLink.up;

  /// the last answer came, but slowly (> [slowAfter]) — the till stays online
  bool get isSlow => (lastRoundTrip.value ?? Duration.zero) > slowAfter && isUp;

  final List<Duration> _recent = [];

  /// The timeout the next probe gets: adapts to the link so a slow-but-working network is not cut off.
  Duration get currentTimeout {
    if (_recent.isEmpty) return probeTimeout;
    final sorted = [..._recent]..sort();
    final median = sorted[sorted.length ~/ 2];
    final want = Duration(milliseconds: median.inMilliseconds * 3);
    if (want < probeTimeout) return probeTimeout;
    return want > maxProbeTimeout ? maxProbeTimeout : want;
  }

  int _consecutiveFailures = 0; // weighted (a fast failure counts 2)
  StreamSubscription<void>? _connSub;
  Duration _currentOpenFor = Duration.zero;
  DateTime? _nextProbeAt;
  Future<bool>? _inFlight;
  Timer? _timer;
  bool _foreground = true;

  // one shared client: the connection (TCP + TLS) is reused between pings instead of being set up cold every time (a cold connect over a mobile
  // network can take 1.5 s on its own)
  static final Dio _dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 10), validateStatus: (s) => s != null && s < 500));

  static Future<bool> _httpProbe(Duration timeout) => httpProbe('${ApiConstants.baseUrl}/health/live', timeout);

  /// One GET: true when the server ANSWERED (2xx/3xx/4xx), false on no answer, a timeout or a 5xx. Public for tests (a fake adapter).
  static Future<bool> httpProbe(String url, Duration timeout, {Dio? client}) async {
    final cancel = CancelToken();
    try {
      final r = await (client ?? _dio).get(url, cancelToken: cancel).timeout(timeout, onTimeout: () {
        cancel.cancel('probe timeout');
        throw TimeoutException('probe');
      });
      return r.statusCode != null && r.statusCode! < 500; // 2xx / 3xx / 4xx = the server answered
    } catch (e) {
      if (e is DioException) {
        NetLog.fromError(e);
      } else if (e is TimeoutException) {
        NetLog.failure(method: 'GET', path: url, kindText: 'timeout', took: timeout, up: false);
      }
      return false;
    }
  }

  /// Starts the periodic ping (and the first probe, in the background).
  void start() {
    WidgetsBinding.instance.addObserver(this);
    _timer?.cancel();
    // tick often enough to retry a closed-off server within seconds; while up, only every [pingEvery]
    var sinceLast = Duration.zero;
    const tick = Duration(seconds: 3);
    _timer = Timer.periodic(tick, (_) {
      if (!_foreground) return;
      sinceLast += tick;
      if (isUp && sinceLast < pingEvery) return;
      sinceLast = Duration.zero;
      unawaited(check());
    });
    _connSub?.cancel();
    final changes = connectivityChanges ?? _platformConnectivity();
    _connSub = changes?.listen((_) => unawaited(recheckNow())); // the network changed: find out now
    unawaited(check());
  }

  static Stream<void>? _platformConnectivity() {
    try {
      return Connectivity().onConnectivityChanged.map((_) {});
    } catch (_) {
      return null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) unawaited(recheckNow()); // coming back: find out now
  }

  Timer? _burst;

  /// The network changed or the app came back: probe NOW (a probe that was started on the old network and is still hanging is not waited
  /// for), forget the back-off, and while the server still does not answer retry after 1 s, 2 s, 4 s … (a Wi-Fi that was just joined often
  /// has no route for the first second). Recovery is seconds, not the next 15 s back-off tick.
  Future<bool> recheckNow() async {
    _burst?.cancel();
    _currentOpenFor = Duration.zero;
    _nextProbeAt = null;
    _inFlight = null; // drop the stale probe; a late answer of it still only reports success/failure
    final ok = await check(force: true);
    if (!ok) _scheduleBurst(const Duration(seconds: 1), 0);
    return ok;
  }

  void _scheduleBurst(Duration after, int n) {
    if (n >= 5) return;
    _burst = Timer(after, () async {
      if (isClosed || (isUp && _consecutiveFailures == 0)) return;
      final ok = await check(force: true);
      if (!ok) _scheduleBurst(Duration(milliseconds: (after.inMilliseconds * 2).clamp(1000, 8000)), n + 1);
    });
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
    final limit = currentTimeout;
    bool ok;
    try {
      ok = await _probe(limit).timeout(limit + const Duration(milliseconds: 300), onTimeout: () => false);
    } catch (_) {
      ok = false;
    }
    final rtt = _clock().difference(t0);
    if (ok) {
      lastRoundTrip.value = rtt;
      _recent.add(rtt);
      if (_recent.length > 5) _recent.removeAt(0);
      reportSuccess(); // answered — slow or not
      return true;
    }
    reportFailure(fast: rtt < fastFailBelow);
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
  void reportFailure({bool fast = false}) {
    _consecutiveFailures += fast ? 2 : 1;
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
    _burst?.cancel();
    _connSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.onClose();
  }
}
