import 'package:dio/dio.dart';
import 'dart:typed_data';
// L1 sync engine + reachability: batched FIFO drain, partial answers, older backend fallback, the circuit breaker, backoff, crash safety
// (kill during sync → no loss, no duplicate), replay idempotency, and a 2000-sale drain that never blocks the event loop.
import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/online_gate.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'l1_local_first_store_test.dart' show payload, receiptFor;

class _MockRepo extends Mock implements PosRepository {}

typedef _Sales = List<({String key, Map<String, dynamic> payload, String? employeeToken, String? provisional})>;
AesGcmQueueCipher _cipher() => AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 7)));

const _ok = (success: true, connectivityError: false, retryable: false, message: null, code: null);
const _lost = (success: false, connectivityError: true, retryable: true, message: 'offline', code: null);
const RawSaleOutcome _bOk = (success: true, retryable: false, message: null, code: null, priceDifferenceMinor: null);

/// A server that remembers idempotency keys, like the real one: the same key twice is ONE sale.
class _Server {
  final created = <String>[];
  final seen = <String>{};
  bool dropResponses = false;
  bool accept(String key) {
    if (seen.add(key)) created.add(key);
    return !dropResponses;
  }
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.h);
  final Future<ResponseBody> Function(RequestOptions) h;
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) => h(options);
  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory tmp;
  late PendingSaleLocalStore store;
  late _MockRepo repo;
  late PendingSaleSyncService svc;
  late DateTime now;

  PendingSaleSyncService build({int batch = 25, ReachabilityService? reach, PendingSaleLocalStore? withStore}) => PendingSaleSyncService(
        posRepository: repo,
        localStore: withStore ?? store,
        currentStoreId: () async => 'st1',
        currentDeviceId: () async => 'DEV',
        clock: () => now,
        persistLastSync: false,
        hasCredentials: () => true,
        batchSize: batch,
        reachability: reach,
      );

  Future<void> queue(String key, {String session = 's1'}) => store.enqueueLocalSale(key, payload(key, session: session), deviceShort: 'DEV', buildReceipt: receiptFor);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    Get.testMode = true;
    registerFallbackValue(<Map<String, dynamic>>[]);
    registerFallbackValue(<({String key, Map<String, dynamic> payload, String? employeeToken, String? provisional})>[]);
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('l1_sync_');
    store = PendingSaleLocalStore(dbPath: '${tmp.path}/q.db', cipher: _cipher());
    repo = _MockRepo();
    now = DateTime(2026, 12, 1, 12);
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features.assignAll({'salesBatch'});
    svc = build();
  });

  tearDown(() async {
    svc.onClose();
    await store.close();
    await tmp.delete(recursive: true);
    ServerCapabilities.releaseTwo.value = null;
    ServerCapabilities.features.clear();
  });

  group('batched drain', () {
    test('25 at a time, oldest first, one request per batch; the queue ends empty and the counts follow', () async {
      for (var i = 0; i < 60; i++) {
        await queue('k$i');
      }
      final calls = <List<String>>[];
      when(() => repo.submitRawSalesBatch(any())).thenAnswer((inv) async {
        final sales = inv.positionalArguments.first as _Sales;
        calls.add([for (final s in sales) s.key]);
        return (unsupported: false, connectivityError: false, retryable: false, message: null, results: [for (final _ in sales) _bOk]);
      });
      await svc.refreshCounts();
      expect(svc.pendingCount.value, 60);
      await svc.syncNow();
      expect(calls.map((c) => c.length), [25, 25, 10]);
      expect([for (final c in calls) ...c], [for (var i = 0; i < 60; i++) 'k$i'], reason: 'FIFO');
      expect(await store.countPending(), 0);
      expect(svc.pendingCount.value, 0);
      expect(svc.justSynced.value, isTrue, reason: 'the pill says "All synced" for a few seconds');
      verifyNever(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken')));
    });

    test('each sale of a batch is answered on its own: ok → removed, retryable → backs off, definite "no" → Needs attention', () async {
      for (final k in ['a', 'b', 'c', 'd']) {
        await queue(k);
      }
      when(() => repo.submitRawSalesBatch(any())).thenAnswer((_) async => (
            unsupported: false,
            connectivityError: false,
            retryable: false,
            message: null,
            results: <RawSaleOutcome>[
              _bOk,
              (success: false, retryable: true, message: 'busy', code: null, priceDifferenceMinor: null),
              (success: false, retryable: false, message: 'Sale too old', code: 'OFFLINE_SALE_TOO_OLD', priceDifferenceMinor: null),
              _bOk,
            ],
          ));
      await svc.syncNow();
      expect((await store.getById('a')), isNull);
      expect((await store.getById('d')), isNull);
      expect((await store.getById('b'))!.isPending, isTrue);
      expect((await store.getById('b'))!.attempts, 1);
      expect((await store.getById('c'))!.isFailed, isTrue);
      expect((await store.getById('c'))!.errorCode, 'OFFLINE_SALE_TOO_OLD');
      expect(svc.failedCount.value, 1);
    });

    test('an older backend (no batch route) falls back to one by one, without losing anything', () async {
      for (final k in ['a', 'b', 'c']) {
        await queue(k);
      }
      when(() => repo.submitRawSalesBatch(any())).thenAnswer((_) async => (unsupported: true, connectivityError: false, retryable: false, message: null, results: const <RawSaleOutcome>[]));
      when(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => _ok);
      await svc.syncNow();
      verify(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).called(3);
      expect(await store.countPending(), 0);
    });

    test('a batch whose request never reached the server: every sale stays, with its own backoff', () async {
      await queue('a');
      await queue('b');
      when(() => repo.submitRawSalesBatch(any())).thenAnswer((_) async => (unsupported: false, connectivityError: true, retryable: true, message: 'offline', results: const <RawSaleOutcome>[]));
      await svc.syncNow();
      expect(await store.countPending(), 2);
      expect((await store.getById('a'))!.attempts, 1);
      expect((await store.getById('a'))!.nextAttemptAt!.isAfter(now), isTrue);
      // nothing is due until the backoff passes
      expect(await store.dueBatch(now: now), isEmpty);
    });
  });

  group('backoff and triggers', () {
    test('exponential backoff, capped at 15 minutes', () {
      expect([for (var i = 0; i < 4; i++) PendingSaleSyncService.backoff(i).inSeconds], [5, 10, 20, 40]);
      expect(PendingSaleSyncService.backoff(20).inMinutes, 15);
    });

    test('enqueueLocalSale kicks the engine right away (no timer needed)', () async {
      when(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => _ok);
      final s = build(batch: 1);
      await s.enqueueLocalSale(payload('now1'), buildReceipt: receiptFor);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(await store.countPending(), 0);
      s.onClose();
    });
  });

  group('crash safety and replay', () {
    test('kill during sync (the answer is lost after the server took the sale) → restart → resend → ONE sale on the server, none lost', () async {
      final server = _Server()..dropResponses = true;
      when(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((inv) async {
        final key = (inv.positionalArguments.first as Map)['idempotencyKey'] as String;
        return server.accept(key) ? _ok : _lost;
      });
      final s1 = build(batch: 1);
      for (final k in ['a', 'b', 'c']) {
        await queue(k);
      }
      await s1.syncNow();
      expect(server.created, ['a'], reason: 'the first send reached the server but its answer never came back → the pass stops (offline)');
      expect(await store.countPending(), 3, reason: 'nothing removed without an answer');
      s1.onClose();
      await store.close(); // "the app is killed"
      // restart: a brand-new store + service on the same file
      store = PendingSaleLocalStore(dbPath: '${tmp.path}/q.db', cipher: _cipher());
      server.dropResponses = false;
      svc = build(batch: 1, withStore: store);
      await svc.syncNow(ignoreBackoff: true);
      expect(server.created, ['a', 'b', 'c'], reason: 'a was NOT created twice');
      expect(await store.countPending(), 0);
    });

    test('replaying a whole queue twice never duplicates (the server answers by key)', () async {
      final server = _Server();
      when(() => repo.submitRawSalesBatch(any())).thenAnswer((inv) async {
        final sales = inv.positionalArguments.first as _Sales;
        for (final s in sales) {
          server.accept(s.key);
        }
        return (unsupported: false, connectivityError: false, retryable: false, message: null, results: [for (final _ in sales) _bOk]);
      });
      for (var i = 0; i < 30; i++) {
        await queue('k$i');
      }
      // pretend the pass was interrupted after the server took everything but before the device removed anything: run it, then re-add the same keys
      await svc.syncNow();
      for (var i = 0; i < 30; i++) {
        await queue('k$i'); // the same intents come back (e.g. restored cart charged again)
      }
      await svc.syncNow();
      expect(server.created.length, 30);
      expect(server.created.toSet().length, 30);
    });

    test('a queued sale survives closing and reopening the database (kill during the write is covered in the store tests)', () async {
      await queue('persist');
      await store.close();
      store = PendingSaleLocalStore(dbPath: '${tmp.path}/q.db', cipher: _cipher());
      final row = await store.getById('persist');
      expect(row, isNotNull);
      expect(row!.payload['localFirst'], true);
      expect(row.payload['offline'], true);
    });
  });

  group('reachability: a real health ping + circuit breaker', () {
    late DateTime t;
    late bool serverUp;
    late bool slow;
    ReachabilityService make() => ReachabilityService(
          probe: (timeout) async {
            if (slow) t = t.add(const Duration(seconds: 3));
            return serverUp;
          },
          clock: () => t,
        );
    setUp(() {
      t = DateTime(2026, 12, 1, 12);
      serverUp = true;
      slow = false;
    });

    test('two failed probes open the circuit at once; one good probe after the pause closes it', () async {
      final r = make();
      expect(await r.check(), isTrue);
      serverUp = false;
      await r.check();
      expect(r.isUp, isTrue, reason: 'one failure is not enough');
      await r.check();
      expect(r.link.value, ServerLink.local);
      // while open and inside its pause: no probe is even attempted
      serverUp = true;
      expect(await r.check(), isFalse);
      expect(r.isUp, isFalse);
      t = t.add(const Duration(seconds: 11));
      expect(await r.check(), isTrue);
      expect(r.isUp, isTrue);
    });

    test('a SLOW but working server stays online (2–4 s answers are a network, not an outage)', () async {
      final r = make();
      slow = true; // every probe answers after 3 s
      for (var i = 0; i < 6; i++) {
        expect(await r.check(force: true), isTrue);
      }
      expect(r.isUp, isTrue);
      expect(r.isSlow, isTrue, reason: 'it is slow, and says so — without going offline');
      expect(r.currentTimeout, greaterThan(const Duration(seconds: 4)), reason: 'the timeout adapts to the link (3 × median)');
    });

    test('while the circuit is open the sync engine sends nothing (and loses nothing)', () async {
      final r = make();
      serverUp = false;
      await r.check();
      await r.check();
      final s = build(reach: r);
      await queue('a');
      await s.syncNow();
      verifyNever(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken')));
      verifyNever(() => repo.submitRawSalesBatch(any()));
      expect(await store.countPending(), 1);
      serverUp = true;
      t = t.add(const Duration(seconds: 30));
      when(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => _ok);
      await s.syncNow(); // the engine probes first, finds the server, drains
      expect(await store.countPending(), 0);
      s.onClose();
    });
  });

  group('reachability: slow, flapping, 4xx, recovery', () {
    late DateTime t;
    late List<Object> answers; // per probe: true / false (instant failure) / 'timeout'
    late int calls;
    ReachabilityService make({Stream<void>? changes}) => ReachabilityService(
          probe: (timeout) async {
            final a = answers[calls++ % answers.length];
            if (a == 'timeout') {
              t = t.add(timeout);
              return false;
            }
            return a as bool;
          },
          clock: () => t,
          connectivityChanges: changes,
        );
    setUp(() {
      t = DateTime(2026, 12, 1, 12);
      calls = 0;
      answers = [true];
    });

    test('timeouts: one or two do not flip the till offline, the third does', () async {
      final r = make();
      answers = ['timeout'];
      await r.check(force: true);
      await r.check(force: true);
      expect(r.isUp, isTrue);
      await r.check(force: true);
      expect(r.link.value, ServerLink.local);
    });

    test('real offline (instant failures: no route / DNS / refused) is seen after two probes', () async {
      final r = make();
      answers = [false];
      await r.check(force: true);
      expect(r.isUp, isTrue);
      await r.check(force: true);
      expect(r.link.value, ServerLink.local);
    });

    test('flapping: a failure between answers never accumulates into offline', () async {
      final r = make();
      answers = ['timeout', true, 'timeout', 'timeout', true, 'timeout', true];
      for (var i = 0; i < 7; i++) {
        await r.check(force: true);
        expect(r.isUp, isTrue, reason: 'probe ${i + 1}');
      }
    });

    test('recovery: the pause is 3 s (not a minute); the first answer closes it; a connectivity change probes at once', () async {
      final r = make();
      answers = [false];
      await r.check(force: true);
      await r.check(force: true);
      expect(r.link.value, ServerLink.local);
      answers = [true];
      expect(await r.check(), isFalse, reason: 'inside the pause no probe is sent');
      t = t.add(const Duration(seconds: 4));
      expect(await r.check(), isTrue);
      expect(r.isUp, isTrue);
      // and forced probes (Wi-Fi came back / app resumed) do not wait for the pause
      answers = [false];
      await r.check(force: true);
      await r.check(force: true);
      expect(r.link.value, ServerLink.local);
      answers = [true];
      expect(await r.check(force: true), isTrue);
      expect(r.isUp, isTrue);
    });

    test('a connectivity change triggers a probe straight away', () async {
      final ctl = StreamController<void>.broadcast();
      final r = make(changes: ctl.stream);
      answers = [false];
      r.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final before = calls;
      ctl.add(null);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(calls, greaterThan(before));
      r.onClose();
      await ctl.close();
    });

    test('the HTTP probe: 200 and 404 / 401 / 403 mean reachable, 500 and no answer mean down, a slow answer within the limit is up', () async {
      Dio client(Future<ResponseBody> Function(RequestOptions) h) => Dio(BaseOptions(validateStatus: (s) => s != null && s < 500))..httpClientAdapter = _FakeAdapter(h);
      Future<ResponseBody> status(int code, {Duration after = Duration.zero}) async {
        await Future<void>.delayed(after);
        return ResponseBody.fromString('', code);
      }
      for (final code in [200, 401, 403, 404]) {
        expect(await ReachabilityService.httpProbe('https://x/health/live', const Duration(seconds: 2), client: client((_) => status(code))), isTrue, reason: '$code');
      }
      expect(await ReachabilityService.httpProbe('https://x', const Duration(seconds: 2), client: client((_) => status(500))), isFalse);
      expect(await ReachabilityService.httpProbe('https://x', const Duration(seconds: 2), client: client((_) => status(503))), isFalse);
      expect(await ReachabilityService.httpProbe('https://x', const Duration(seconds: 3), client: client((_) => status(200, after: const Duration(milliseconds: 600)))), isTrue, reason: 'slow but answered');
      expect(await ReachabilityService.httpProbe('https://x', const Duration(milliseconds: 200), client: client((_) => status(200, after: const Duration(seconds: 2)))), isFalse, reason: 'cut off at the limit');
      expect(await ReachabilityService.httpProbe('https://x', const Duration(seconds: 1), client: client((o) async => throw DioException.connectionError(requestOptions: o, reason: 'no route'))), isFalse, reason: 'nothing answers');
    });
  });

  group('online-only tenders fail fast', () {
    test('unreachable server → OnlineRequiredException with a plain message, never a hang', () async {
      final r = ReachabilityService(probe: (_) async => false);
      await r.check();
      await r.check();
      OnlineGate.reachabilityOverride = r;
      final watch = Stopwatch()..start();
      await expectLater(OnlineGate.run('Store credit', () async => 'never'), throwsA(isA<OnlineRequiredException>().having((e) => e.message, 'message', contains('Store credit: this needs an internet connection'))));
      expect(watch.elapsedMilliseconds, lessThan(500));
      OnlineGate.reachabilityOverride = null;
    });

    test('a server that answers too slowly is cut off at the limit and the breaker learns from it', () async {
      final r = ReachabilityService(probe: (_) async => true);
      OnlineGate.reachabilityOverride = r;
      final watch = Stopwatch()..start();
      await expectLater(
        OnlineGate.run('A coupon check', () => Future<String>.delayed(const Duration(seconds: 5), () => 'late'), timeout: const Duration(milliseconds: 150)),
        throwsA(isA<OnlineRequiredException>()),
      );
      expect(watch.elapsedMilliseconds, lessThan(1500));
      OnlineGate.reachabilityOverride = null;
    });

    test('reachable server → the call goes through', () async {
      final r = ReachabilityService(probe: (_) async => true);
      OnlineGate.reachabilityOverride = r;
      expect(await OnlineGate.run('Raast QR', () async => 42), 42);
      OnlineGate.reachabilityOverride = null;
    });
  });

  test('2000 queued sales drain without blocking the event loop (no UI jank)', () async {
    // 2000 write-ahead sales (this is also a throughput check of the write path)
    final w = Stopwatch()..start();
    for (var i = 0; i < 2000; i++) {
      await store.enqueueLocalSale('p$i', payload('p$i', session: 's${i % 3}'), deviceShort: 'DEV', buildReceipt: receiptFor, stockTaken: {'v${i % 7}': 1});
    }
    final writeMs = w.elapsedMilliseconds;
    var batches = 0;
    when(() => repo.submitRawSalesBatch(any())).thenAnswer((inv) async {
      batches++;
      final sales = inv.positionalArguments.first as _Sales;
      await Future<void>.delayed(const Duration(milliseconds: 1)); // the network
      return (unsupported: false, connectivityError: false, retryable: false, message: null, results: [for (final _ in sales) _bOk]);
    });
    // frame-pacing probe: a 4 ms ticker; the gap between ticks is the longest the loop was blocked
    var last = DateTime.now();
    var maxGapMs = 0;
    final ticker = Timer.periodic(const Duration(milliseconds: 4), (_) {
      final n = DateTime.now();
      final gap = n.difference(last).inMilliseconds;
      if (gap > maxGapMs) maxGapMs = gap;
      last = n;
    });
    final d = Stopwatch()..start();
    await svc.syncNow();
    ticker.cancel();
    // ignore: avoid_print
    print('L1 drain: 2000 sales written in ${writeMs}ms (${(writeMs / 2000).toStringAsFixed(2)} ms/sale), drained in ${d.elapsedMilliseconds}ms in $batches batches, longest event-loop stall ${maxGapMs}ms');
    expect(await store.countPending(), 0);
    expect(batches, 80);
    expect(maxGapMs, lessThan(250), reason: 'no single step of the drain may hold the UI isolate for a frame budget multiple');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
