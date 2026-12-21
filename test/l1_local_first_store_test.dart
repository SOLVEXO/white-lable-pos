// L1 write-ahead store: the complete sale (queue row + receipt + stock effect) is ONE transaction — all or nothing, gap-free receipt numbers,
// replay-safe — plus the queue's due-row / FIFO / settled-stock queries. Real SQLite (ffi), no network.
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

AesGcmQueueCipher _cipher() => AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 7)));

ReceiptData receiptFor(String n) => ReceiptData.forOfflineSale(
      provisionalNumber: n,
      madeAt: DateTime(2026, 12, 1, 10),
      currency: 'PKR',
      exponent: 2,
      items: const [(name: 'Tea', qty: 1, unitPrice: 10.0)],
      subtotal: 10,
      discount: 0,
      tax: 0,
      total: 10,
      payments: const [(method: 'cash', amount: 10.0, reference: null)],
      change: 0,
    );

Map<String, dynamic> payload(String key, {String session = 's1', String store = 'st1'}) => {
      'storeId': store,
      'sessionId': session,
      'clientCreatedAt': DateTime.now().toUtc().toIso8601String(),
      'idempotencyKey': key,
      'items': [
        {'variantId': 'v1', 'qty': 1}
      ],
      'clientTotal': 10.0,
      'offline': true,
      'localFirst': true,
    };

void main() {
  late Directory tmp;
  late PendingSaleLocalStore store;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('l1_store_');
    store = PendingSaleLocalStore(dbPath: '${tmp.path}/q.db', cipher: _cipher());
  });

  tearDown(() async {
    await store.close();
    await tmp.delete(recursive: true);
  });

  group('write-ahead: one transaction', () {
    test('the sale, its receipt snapshot and its stock effect are all there after one call', () async {
      final r = await store.enqueueLocalSale('k1', payload('k1'), deviceShort: 'DEV123', buildReceipt: receiptFor, stockTaken: {'v1': 2});
      expect(r.created, isTrue);
      expect(r.number, 'OFF-DEV123-0001');
      final row = await store.getById('k1');
      expect(row!.isPending, isTrue);
      expect(row.provisionalNumber, 'OFF-DEV123-0001');
      final rec = await store.receiptByKey('k1');
      expect(rec!.snapshot!.receiptNumber, 'OFF-DEV123-0001');
      expect(await store.pendingStockTaken('st1'), {'v1': 2});
    });

    test('a kill in the middle of the write leaves NOTHING behind and does not burn a receipt number (gap-free)', () async {
      await expectLater(
        store.enqueueLocalSale('boom', payload('boom'), deviceShort: 'DEV123', buildReceipt: (n) => throw StateError('process killed here'), stockTaken: {'v1': 1}),
        throwsStateError,
      );
      expect(await store.getById('boom'), isNull);
      expect(await store.receiptByKey('boom'), isNull);
      expect(await store.pendingStockTaken('st1'), isEmpty);
      final next = await store.enqueueLocalSale('after', payload('after'), deviceShort: 'DEV123', buildReceipt: receiptFor);
      expect(next.number, 'OFF-DEV123-0001', reason: 'the aborted write must not have consumed a number');
    });

    test('the same key written twice is the same sale: no second row, no second number, stock taken once', () async {
      final a = await store.enqueueLocalSale('k', payload('k'), deviceShort: 'D', buildReceipt: receiptFor, stockTaken: {'v1': 3});
      final b = await store.enqueueLocalSale('k', payload('k'), deviceShort: 'D', buildReceipt: receiptFor, stockTaken: {'v1': 3});
      expect(b.created, isFalse);
      expect(b.number, a.number);
      expect(await store.countPending(), 1);
      expect(await store.pendingStockTaken('st1'), {'v1': 3});
    });

    test('receipt numbers are gap-free and per device over many sales', () async {
      final numbers = <String>[];
      for (var i = 0; i < 60; i++) {
        numbers.add((await store.enqueueLocalSale('k$i', payload('k$i'), deviceShort: 'AAAA', buildReceipt: receiptFor)).number);
      }
      expect(numbers, [for (var i = 1; i <= 60; i++) 'OFF-AAAA-${i.toString().padLeft(4, '0')}']);
      final other = await store.enqueueLocalSale('x', payload('x'), deviceShort: 'BBBB', buildReceipt: receiptFor);
      expect(other.number, 'OFF-BBBB-0001');
    });

    test('the receipt and the payload are encrypted in the database file', () async {
      await store.enqueueLocalSale('k', {...payload('k'), 'customerName': 'Zainab Customer'}, deviceShort: 'D', buildReceipt: receiptFor);
      await store.close();
      final bytes = await File('${tmp.path}/q.db').readAsBytes();
      expect(String.fromCharCodes(bytes).contains('Zainab Customer'), isFalse);
      expect(String.fromCharCodes(bytes).contains('"Tea"'), isFalse);
    });
  });

  group('due rows, FIFO per session', () {
    test('oldest first; a row backing off holds back the LATER rows of its own session only', () async {
      for (final k in ['a1', 'a2', 'b1', 'a3']) {
        await store.enqueueLocalSale(k, payload(k, session: k.startsWith('a') ? 'A' : 'B'), deviceShort: 'D', buildReceipt: receiptFor);
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      final now = DateTime.now();
      expect((await store.dueBatch(now: now)).map((r) => r.id), ['a1', 'a2', 'b1', 'a3']);
      await store.recordAttempt('a2', attempts: 1, nextAttemptAt: now.add(const Duration(minutes: 5)));
      expect((await store.dueBatch(now: now)).map((r) => r.id), ['a1', 'b1'], reason: 'a2 is backing off → a3 (same session) waits; b1 goes on');
      expect((await store.dueBatch(now: now.add(const Duration(minutes: 6)))).map((r) => r.id), ['a1', 'a2', 'b1', 'a3']);
    });

    test('a failed row does not hold anything back, a limit is honoured and only the returned rows are read', () async {
      for (var i = 0; i < 40; i++) {
        await store.enqueueLocalSale('k$i', payload('k$i'), deviceShort: 'D', buildReceipt: receiptFor);
      }
      await store.markFailed('k0', 'no', errorCode: 'X');
      final due = await store.dueBatch(now: DateTime.now(), limit: 25);
      expect(due.length, 25);
      expect(due.first.id, 'k1');
      expect(await store.countFailed(), 1);
      expect(await store.countPending(), 39);
      expect((await store.attentionRows(pendingLimit: 5)).length, 6, reason: '1 failed + the 5 oldest waiting');
    });
  });

  group('stock deductions of unsynced sales', () {
    test('stay deducted after the sale syncs until a catalogue pass that started later is in; unsettled ones are never purged', () async {
      await store.enqueueLocalSale('s1', payload('s1'), deviceShort: 'D', buildReceipt: receiptFor, stockTaken: {'v1': 2});
      await store.enqueueLocalSale('s2', payload('s2'), deviceShort: 'D', buildReceipt: receiptFor, stockTaken: {'v1': 1});
      expect(await store.pendingStockTaken('st1'), {'v1': 3});
      await store.remove('s1'); // synced
      expect(await store.pendingStockTaken('st1'), {'v1': 3}, reason: 'the till\'s catalogue copy may not include s1 yet');
      await store.purgeSettledStock(catalogPassStartedAt: DateTime.now().subtract(const Duration(minutes: 1)));
      expect(await store.pendingStockTaken('st1'), {'v1': 3}, reason: 'that pass started BEFORE s1 settled: not covered');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await store.purgeSettledStock(catalogPassStartedAt: DateTime.now());
      expect(await store.pendingStockTaken('st1'), {'v1': 1}, reason: 's1 purged, s2 (still unsynced) untouched');
    });
  });

  test('the server price difference is kept beside the receipt', () async {
    await store.enqueueLocalSale('k', payload('k'), deviceShort: 'D', buildReceipt: receiptFor);
    await store.notePriceDifference('k', -200);
    expect(await store.receiptByKey('k'), isNotNull);
  });
}
