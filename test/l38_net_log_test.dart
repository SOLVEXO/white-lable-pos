// L3.8: field diagnostics — one short, safe, rate-limited line per network failure (kind, method, masked path, duration, up/down).
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/network/net_log.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.h);
  final Future<ResponseBody> Function(RequestOptions) h;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) => h(o);
  @override
  void close({bool force = false}) {}
}

void main() {
  late List<String> lines;
  late DateTime now;

  setUp(() {
    NetLog.reset();
    lines = [];
    now = DateTime(2026, 12, 23, 12);
    NetLog.clock = () => now;
    NetLog.sink = lines.add;
  });

  DioException err(DioExceptionType t, {Object? error, int? status}) {
    final o = RequestOptions(path: '/api/pos/sales/6a9ff2229d33208f137544ea/status', method: 'POST', queryParameters: {'token': 'SECRET'});
    return DioException(requestOptions: o, type: t, error: error, response: status == null ? null : Response(requestOptions: o, statusCode: status, data: {'customer': 'Sara 0300'}));
  }

  test('ids are masked and the query string is dropped', () {
    expect(NetLog.safePath('/api/pos/online-orders/6a9ff2229d33208f137544ea/status?token=abc&x=1'), '/api/pos/online-orders/:id/status');
    expect(NetLog.safePath('https://api.solvexo.store/api/pos/receipts/123456/x'), '/api/pos/receipts/:id/x');
    expect(NetLog.safePath('/health/live'), '/health/live');
  });

  test('every failure kind is told apart, and only an answered 4xx counts as up', () {
    expect(NetLog.kindOf(err(DioExceptionType.connectionTimeout)), NetErrorKind.timeout);
    expect(NetLog.kindOf(err(DioExceptionType.receiveTimeout)), NetErrorKind.timeout);
    expect(NetLog.kindOf(err(DioExceptionType.connectionError, error: const SocketException('Failed host lookup: api.solvexo.store'))), NetErrorKind.dns);
    expect(NetLog.kindOf(err(DioExceptionType.connectionError, error: const SocketException('Connection refused'))), NetErrorKind.connect);
    expect(NetLog.kindOf(err(DioExceptionType.unknown, error: const HandshakeException('bad'))), NetErrorKind.tls);
    expect(NetLog.kindOf(err(DioExceptionType.badCertificate)), NetErrorKind.tls);
    expect(NetLog.kindOf(err(DioExceptionType.badResponse, status: 404)), NetErrorKind.http4xx);
    expect(NetLog.kindOf(err(DioExceptionType.badResponse, status: 503)), NetErrorKind.http5xx);
    expect(NetLog.countsAsUp(NetErrorKind.http4xx), isTrue);
    for (final k in [NetErrorKind.timeout, NetErrorKind.dns, NetErrorKind.tls, NetErrorKind.connect, NetErrorKind.http5xx]) {
      expect(NetLog.countsAsUp(k), isFalse, reason: k.name);
    }
  });

  test('the line carries kind, method, masked path, duration and up/down — and nothing else (no query, token, body, customer data)', () {
    NetLog.fromError(err(DioExceptionType.receiveTimeout));
    NetLog.fromError(err(DioExceptionType.badResponse, status: 403));
    expect(lines, hasLength(2));
    expect(lines[0], 'net timeout POST /api/pos/sales/:id/status 0ms reach=down');
    expect(lines[1], 'net HTTP 403 POST /api/pos/sales/:id/status 0ms reach=up');
    for (final l in lines) {
      expect(l, isNot(contains('SECRET')));
      expect(l, isNot(contains('Sara')));
      expect(l, isNot(contains('6a9ff')));
      expect(l, isNot(contains('?')));
    }
  });

  test('rate limit: the same failure once per 30 s, and at most 20 lines a minute', () {
    final e = err(DioExceptionType.connectionTimeout);
    for (var i = 0; i < 10; i++) {
      NetLog.fromError(e);
    }
    expect(lines, hasLength(1));
    now = now.add(const Duration(seconds: 31));
    NetLog.fromError(e);
    expect(lines, hasLength(2));
    now = now.add(const Duration(minutes: 2));
    lines.clear();
    for (var i = 0; i < 50; i++) {
      NetLog.failure(method: 'GET', path: '/p$i', kindText: 'timeout', took: Duration.zero, up: false);
    }
    expect(lines, hasLength(NetLog.perMinute));
    expect(NetLog.recent.length, lessThanOrEqualTo(NetLog.keep));
  });

  test('the Dio interceptor logs a 503 answer and a timeout with their duration, and stays silent on success and 4xx answers handled by the caller', () async {
    final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 500))..interceptors.add(NetLogInterceptor());
    dio.httpClientAdapter = _Adapter((o) async {
      if (o.path == '/ok') return ResponseBody.fromString('', 200);
      if (o.path == '/slow503') {
        now = now.add(const Duration(milliseconds: 1800));
        return ResponseBody.fromString('', 503);
      }
      throw DioException.connectionTimeout(timeout: const Duration(seconds: 4), requestOptions: o);
    });
    await dio.get('/ok');
    await dio.get('/slow503').then((_) {}, onError: (_) {});
    await dio.get('/hang').then((_) {}, onError: (_) {});
    expect(lines, hasLength(2));
    expect(lines[0], 'net HTTP 503 GET /slow503 1800ms reach=down');
    expect(lines[1], startsWith('net timeout GET /hang'));
  });
}
