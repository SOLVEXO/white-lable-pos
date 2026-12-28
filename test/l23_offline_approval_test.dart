// L2.3: offline manager-PIN approval (verifier, lockout, removal, token), returned units back on the local shelf, ledger for a queued sale,
// and the background refresh of "already returned".
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hashing;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/offline_approval_service.dart';
import 'package:solvexo_pos/app/data/services/offline_upkeep_service.dart';
import 'package:solvexo_pos/app/data/services/reprint_gate.dart';
import 'package:solvexo_pos/utils/sale_ledger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'l1_local_first_store_test.dart' show payload, receiptFor;

class _MockRepo extends Mock implements PosRepository {}

AesGcmQueueCipher _cipher() => AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 7)));
final _key = base64Encode(List.filled(32, 9));

OfflineApprovalService _svc(DateTime Function() clock) => OfflineApprovalService(cipher: _cipher(), clock: clock, iterations: 1000);

Future<OfflineApprovalService> _ready(DateTime Function() clock) async {
  final s = _svc(clock);
  await s.rememberManager(storeId: 'st1', employeeId: 'm1', email: 'Mia@x.com', name: 'Mia', pin: '4321');
  await s.applyApproverList(storeId: 'st1', deviceKey: _key, approvers: [
    {'employeeId': 'm1', 'role': 'manager', 'active': true, 'pinVersion': 'pv1'},
  ]);
  return s;
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('offline manager approval', () {
    test('correct PIN offline → a signed approval the server can verify (MAC over the payload, approver id, store, time, PIN version)', () async {
      final now = DateTime(2026, 12, 22, 12);
      final s = await _ready(() => now);
      final r = await s.approve(storeId: 'st1', email: ' mia@X.com ', pin: '4321');
      expect(r.ok, isTrue);
      final parts = r.token!.split('.');
      expect(parts[0], 'offapp');
      final body = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map;
      expect(body, {'e': 'm1', 's': 'st1', 't': now.millisecondsSinceEpoch, 'n': body['n'], 'p': 'pv1'});
      final mac = hashing.Hmac(hashing.sha256, base64Decode(_key)).convert(utf8.encode(parts[1]));
      expect(parts[2], base64Url.encode(mac.bytes).replaceAll('=', ''));
    });

    test('the sealed blob holds neither the PIN nor anything readable', () async {
      final s = await _ready(DateTime.now);
      final raw = (await SharedPreferences.getInstance()).getString('pos_offline_approval_v1')!;
      expect(raw.startsWith('v2:'), isTrue);
      expect(raw.contains('4321'), isFalse);
      expect(raw.contains('mia@x.com'), isFalse);
      expect(await s.hasVerifiers('st1'), isTrue);
    });

    test('5 wrong PINs lock that manager (5 min, then escalating); a right PIN is refused while locked; the lock survives a restart and is per manager', () async {
      var now = DateTime(2026, 12, 22, 12);
      final s = await _ready(() => now);
      await s.rememberManager(storeId: 'st1', employeeId: 'm2', email: 'sam@x.com', name: 'Sam', pin: '1111');
      await s.applyApproverList(storeId: 'st1', deviceKey: _key, approvers: [
        {'employeeId': 'm1', 'role': 'manager', 'active': true, 'pinVersion': 'pv1'},
        {'employeeId': 'm2', 'role': 'manager', 'active': true, 'pinVersion': 'pv2'},
      ]);
      for (var i = 1; i <= 4; i++) {
        final w = await s.approve(storeId: 'st1', email: 'mia@x.com', pin: '0000');
        expect(w.kind, 'wrong');
        expect(w.attemptsLeft, 5 - i);
      }
      final locked = await s.approve(storeId: 'st1', email: 'mia@x.com', pin: '0000');
      expect(locked.kind, 'locked');
      expect(locked.lockedUntil, now.add(const Duration(minutes: 5)));
      expect((await s.approve(storeId: 'st1', email: 'mia@x.com', pin: '4321')).kind, 'locked'); // even the right PIN
      expect((await s.approve(storeId: 'st1', email: 'sam@x.com', pin: '1111')).ok, isTrue); // another manager is unaffected

      // app restart: a brand-new service object reads the same sealed state
      final again = _svc(() => now);
      expect((await again.approve(storeId: 'st1', email: 'mia@x.com', pin: '4321')).kind, 'locked');

      now = now.add(const Duration(minutes: 6));
      for (var i = 0; i < 4; i++) {
        await again.approve(storeId: 'st1', email: 'mia@x.com', pin: '0000');
      }
      final second = await again.approve(storeId: 'st1', email: 'mia@x.com', pin: '0000');
      expect(second.lockedUntil, now.add(const Duration(minutes: 15))); // escalated
      now = now.add(const Duration(minutes: 16));
      expect((await again.approve(storeId: 'st1', email: 'mia@x.com', pin: '4321')).ok, isTrue);
    });

    test('verifiers are removed for a deactivated / demoted / removed manager and for a changed PIN; an unknown manager gets no approval', () async {
      final s = await _ready(DateTime.now);
      expect(await s.applyApproverList(storeId: 'st1', deviceKey: _key, approvers: [{'employeeId': 'm1', 'role': 'manager', 'active': false, 'pinVersion': 'pv1'}]), 1);
      expect((await s.approve(storeId: 'st1', email: 'mia@x.com', pin: '4321')).kind, 'none');

      final s2 = await _ready(DateTime.now);
      expect(await s2.applyApproverList(storeId: 'st1', deviceKey: _key, approvers: [{'employeeId': 'm1', 'role': 'manager', 'active': true, 'pinVersion': 'CHANGED'}]), 1);
      expect(await s2.hasVerifiers('st1'), isFalse);

      final s3 = await _ready(DateTime.now);
      // FIX-10: a demoted manager keeps their offline SIGN-IN but can no longer approve anything
      expect(await s3.applyApproverList(storeId: 'st1', deviceKey: _key, approvers: [{'employeeId': 'm1', 'role': 'cashier', 'active': true, 'pinVersion': 'pv1'}]), 0);
      expect((await s3.approve(storeId: 'st1', email: 'mia@x.com', pin: '4321')).kind, 'none');
      expect((await s3.login(storeId: 'st1', email: 'mia@x.com', pin: '4321')).ok, isTrue);
      final s4 = await _ready(DateTime.now);
      expect(await s4.applyApproverList(storeId: 'st1', deviceKey: _key, approvers: const []), 1);
      expect((await s4.approve(storeId: 'st1', email: 'nobody@x.com', pin: '1')).kind, 'none');
    });

    test('a revoked / reset device wipes every verifier', () async {
      final s = await _ready(DateTime.now);
      await s.wipe();
      expect(await _svc(DateTime.now).hasVerifiers('st1'), isFalse);
    });

    test('approvals with no queue row (a reprint) wait in a sealed outbox until reported', () async {
      final s = await _ready(DateTime.now);
      await s.queueReport({'token': 'offapp.x.y', 'purpose': 'reprint'});
      expect((await _svc(DateTime.now).pendingReports()).single['purpose'], 'reprint');
      await s.dropReports(1);
      expect(await s.pendingReports(), isEmpty);
    });
  });

  group('restock + ledger for queued sales', () {
    late Directory tmp;
    late PendingSaleLocalStore store;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('l23_');
      store = PendingSaleLocalStore(dbPath: '${tmp.path}/q.db', cipher: _cipher());
    });
    tearDown(() async {
      await store.close();
      await tmp.delete(recursive: true);
    });

    test('returned units (negative delta) put stock back on the local shelf at once; settled when the row syncs', () async {
      await store.enqueueLocalSale('s1', payload('s1'), deviceShort: 'DEV', buildReceipt: receiptFor, stockTaken: {'v1': 3});
      await store.enqueueLocalSale('r1', payload('r1'), deviceShort: 'DEV', buildReceipt: receiptFor, stockTaken: {'v1': -2});
      expect(await store.pendingStockTaken('st1'), {'v1': 1});
      await store.remove('r1');
      expect(await store.pendingStockTaken('st1'), {'v1': 1}); // still counted until a catalogue pass that began after the sync carries it
      await store.purgeSettledStock(catalogPassStartedAt: DateTime.now().add(const Duration(minutes: 1)));
      expect(await store.pendingStockTaken('st1'), {'v1': 3}); // …then the return's units are in the server count: reconciled
    });

    test('a sale queued after a lost connection gets its ledger entry in the same transaction (with the queue number)', () async {
      final l = LedgerSale.fromCart(
        key: 'q1', storeId: 'st1', createdAt: DateTime.now(), exponent: 2, currency: 'USD', discountMinor: 0, taxMinor: 0, totalMinor: 1000,
        tenders: const [LedgerTender('cash', 1000)],
        items: const [(name: 'Tea', variantId: 'v1', productId: 'p1', qty: 1, unitMinor: 1000, grossMinor: 1000, taxable: false, isCustom: false)],
      );
      final number = await store.enqueue('q1', payload('q1'), deviceShort: 'DEV', ledger: l);
      final got = await store.ledgerByKey('q1');
      expect(got, isNotNull);
      expect(got!.localNumber, number);
      expect(got.totalMinor, 1000);
    });
  });

  group('background refresh of "already returned"', () {
    test('applies only the changed sales, keeps a cursor across passes and follows hasMore', () async {
      final repo = _MockRepo();
      final applied = <String, Map<int, int>>{};
      var call = 0;
      DateTime? sawSince;
      when(() => repo.refreshOfflineApprovers(any())).thenAnswer((_) async => true);
      when(() => repo.returnedSince(any(), since: any(named: 'since'))).thenAnswer((i) async {
        call++;
        sawSince = i.namedArguments[#since] as DateTime?;
        if (call == 1) {
          return (sales: [{'saleId': 'a', 'idempotencyKey': 'k1', 'returned': [1, 0]}, {'saleId': 'b', 'idempotencyKey': null, 'returned': [1]}], cursor: '2026-12-20T10:00:00.000Z', hasMore: true);
        }
        if (call == 2) return (sales: [{'saleId': 'c', 'idempotencyKey': 'k2', 'returned': [0, 2]}], cursor: '2026-12-21T10:00:00.000Z', hasMore: false);
        return (sales: <Map<String, dynamic>>[], cursor: '2026-12-21T10:00:00.000Z', hasMore: false);
      });
      when(() => repo.reportOfflineApproval(any(), any())).thenAnswer((_) async => true);
      final svc = OfflineUpkeepService(repository: repo, approvals: _svc(DateTime.now), storeId: () async => 'st1', applyReturned: (k, m) async => applied[k] = m);
      await svc.run('st1');
      expect(applied, {'k1': {0: 1}, 'k2': {1: 2}});
      expect(sawSince, DateTime.parse('2026-12-20T10:00:00.000Z')); // page 2 asked from page 1's cursor
      call = 5;
      await svc.run('st1');
      expect(sawSince, DateTime.parse('2026-12-21T10:00:00.000Z')); // next pass resumes from the saved cursor
    });

    test('approval reports are sent when online and dropped only once the server took them', () async {
      final repo = _MockRepo();
      final approvals = _svc(DateTime.now);
      await approvals.queueReport({'token': 't1'});
      await approvals.queueReport({'token': 't2'});
      when(() => repo.refreshOfflineApprovers(any())).thenAnswer((_) async => true);
      when(() => repo.returnedSince(any(), since: any(named: 'since'))).thenAnswer((_) async => null);
      var n = 0;
      when(() => repo.reportOfflineApproval(any(), any())).thenAnswer((_) async => ++n == 1); // 2nd fails
      final svc = OfflineUpkeepService(repository: repo, approvals: approvals, storeId: () async => 'st1', applyReturned: (k, m) async {});
      await svc.run('st1');
      expect((await approvals.pendingReports()).map((e) => e['token']), ['t2']);
    });
  });

  test('reprint offline in a PIN-required store: an offline manager approval lets it print and is queued for the server\'s audit log', () async {
    final repo = _MockRepo();
    when(() => repo.recordReprint(any(), documentType: any(named: 'documentType'), documentId: any(named: 'documentId'), reason: any(named: 'reason'), approverToken: any(named: 'approverToken'), kind: any(named: 'kind')))
        .thenAnswer((_) async => (success: false, code: null, message: null, reprintNumber: null, kind: null));
    final go = await ReprintGate(repository: repo, approvals: _svc(DateTime.now), askManager: (_) async => 'offapp.p.m').record(storeId: 'st1', documentType: 'sale', documentId: 'd1', requirePinCached: true);
    expect([go.ok, go.number], [true, null]);
    final q = await _svc(DateTime.now).pendingReports();
    expect(q.single, containsPair('documentId', 'd1'));
    expect(q.single['token'], 'offapp.p.m');
  });
}
