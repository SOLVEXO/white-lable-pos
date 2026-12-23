import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

/// What went wrong with one request, in one word.
enum NetErrorKind { timeout, dns, tls, connect, http4xx, http5xx, cancelled, other }

/// Field diagnostics for network trouble: ONE short line per failure — kind, method, path (ids masked, no query string), duration and whether
/// the reachability rule counts it as "up" (the server answered) or "down". Never a header, a token, a body or customer data.
/// Rate limited (the same failure at most every [sameEvery], and at most [perMinute] lines a minute overall) so a flapping link cannot flood the log.
/// Lines go to `developer.log` (name `solvexo.net`, shows in logcat in every build mode) and to [recent] (the last [keep] lines, for a support screen).
class NetLog {
  NetLog._();

  static const Duration sameEvery = Duration(seconds: 30);
  static const int perMinute = 20;
  static const int keep = 40;

  static final List<String> recent = <String>[];
  static final Map<String, DateTime> _last = {};
  static final List<DateTime> _minute = [];
  static DateTime Function() clock = DateTime.now;
  static void Function(String line) sink = (line) {
    developer.log(line, name: 'solvexo.net');
    debugPrint('🌐 $line');
  };

  /// `/api/pos/sales/6a9f…/status?x=1` → `/api/pos/sales/:id/status` (24-hex ids, uuids and numbers masked; the query string dropped)
  static String safePath(String raw) {
    final noQuery = raw.split('?').first.split('#').first;
    final path = Uri.tryParse(noQuery)?.path ?? noQuery;
    return path
        .split('/')
        .map((s) => RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(s) || RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F-]{27,}$').hasMatch(s) || RegExp(r'^\d{2,}$').hasMatch(s) ? ':id' : s)
        .join('/');
  }

  static NetErrorKind kindOf(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return NetErrorKind.timeout;
      case DioExceptionType.badCertificate:
        return NetErrorKind.tls;
      case DioExceptionType.cancel:
        return NetErrorKind.cancelled;
      case DioExceptionType.badResponse:
        final c = e.response?.statusCode ?? 0;
        return c >= 500 ? NetErrorKind.http5xx : NetErrorKind.http4xx;
      case DioExceptionType.connectionError:
      case DioExceptionType.unknown:
        final err = e.error;
        if (err is HandshakeException || err is TlsException) return NetErrorKind.tls;
        if (err is SocketException) {
          final m = '${err.message} ${err.osError?.message ?? ''}'.toLowerCase();
          if (m.contains('lookup') || m.contains('resolve') || m.contains('nodename') || m.contains('no address')) return NetErrorKind.dns;
          return NetErrorKind.connect;
        }
        if (err is TimeoutException) return NetErrorKind.timeout;
        return e.type == DioExceptionType.connectionError ? NetErrorKind.connect : NetErrorKind.other;
    }
  }

  /// The reachability rule in one place: the server ANSWERED (any status below 500) → up; no answer, a timeout or a 5xx → down.
  static bool countsAsUp(NetErrorKind k) => k == NetErrorKind.http4xx;

  static String describe(NetErrorKind k, DioException e) => switch (k) {
    NetErrorKind.http4xx || NetErrorKind.http5xx => 'HTTP ${e.response?.statusCode}',
    _ => k.name,
  };

  /// One failure (a rate-limited line). [kindText] is e.g. `timeout` / `dns` / `HTTP 503`.
  static void failure({required String method, required String path, required String kindText, required Duration took, required bool up}) {
    final now = clock();
    final p = safePath(path);
    final key = '$method $p $kindText';
    final seen = _last[key];
    if (seen != null && now.difference(seen) < sameEvery) return;
    _minute.removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
    if (_minute.length >= perMinute) return;
    _minute.add(now);
    _last[key] = now;
    if (_last.length > 200) _last.removeWhere((_, t) => now.difference(t) > sameEvery);
    final line = 'net $kindText $method $p ${took.inMilliseconds}ms reach=${up ? 'up' : 'down'}';
    recent.add(line);
    if (recent.length > keep) recent.removeAt(0);
    sink(line);
  }

  static void fromError(DioException e) {
    final started = e.requestOptions.extra['_netStart'];
    final took = started is int ? Duration(milliseconds: clock().millisecondsSinceEpoch - started) : Duration.zero;
    final k = kindOf(e);
    failure(method: e.requestOptions.method, path: e.requestOptions.path, kindText: describe(k, e), took: took, up: countsAsUp(k));
  }

  @visibleForTesting
  static void reset() {
    recent.clear();
    _last.clear();
    _minute.clear();
    clock = DateTime.now;
  }
}

/// Added FIRST on the shared Dio: stamps the start of a request and writes the one-line failure through [NetLog].
class NetLogInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.extra['_netStart'] = NetLog.clock().millisecondsSinceEpoch;
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    final c = response.statusCode ?? 0;
    if (c >= 500) {
      final s = response.requestOptions.extra['_netStart'];
      final took = s is int ? Duration(milliseconds: NetLog.clock().millisecondsSinceEpoch - s) : Duration.zero;
      NetLog.failure(method: response.requestOptions.method, path: response.requestOptions.path, kindText: 'HTTP $c', took: took, up: false);
    }
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    NetLog.fromError(err);
    handler.next(err);
  }
}
