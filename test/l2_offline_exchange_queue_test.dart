// L2.1 offline exchange plumbing: an exchange is a queue row; it is replayed ALONE and IN ORDER after the original sale, waits (never fails) while
// the original is not on the server yet, is idempotent, and a definite "no" parks it for a manager.
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'l1_local_first_store_test.dart' show payload, receiptFor;

class _MockRepo extends Mock implements PosRepository {}

typedef _R = ({bool success, bool connectivityError, bool retryable, String? message, String? code});
const _R _ok = (success: true, connectivityError: false, retryable: false, message: null, code: null);
const _R _wait = (success: false, connectivityError: false, retryable: true, message: 'not yet', code: 'ORIGINAL_NOT_SYNCED');
const _R _no = (success: false, connectivityError: false, retryable: false, message: 'Return window closed', code: 'RETURN_WINDOW_CLOSED');

void main() {
  late Directory tmp;
  late PendingSaleLocalStore store;
  late _MockRepo repo;
  late PendingSaleSyncService svc;
  late DateTime now;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    Get.testMode = true;
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('l2_exq_');
    store = PendingSaleLocalStore(dbPath: '${tmp.path}/q.db', cipher: AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 7))));
    repo = _MockRepo();
    now = DateTime(2026, 12, 1, 12);
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features.assignAll({'salesBatch'});
    svc = PendingSaleSyncService(posRepository: repo, localStore: store, currentStoreId: () async => 'st1', currentDeviceId: () async => 'DEV', clock: () => now, persistLastSync: false, hasCredentials: () => true, batchSize: 25);
  });

  tearDown(() async {
    svc.onClose();
    await store.close();
    await tmp.delete(recursive: true);
    ServerCapabilities.releaseTwo.value = null;
    ServerCapabilities.features.clear();
  });

  Future<void> queueSale(String key) => store.enqueueLocalSale(key, payload(key), deviceShort: 'DEV', buildReceipt: receiptFor);
  Future<void> queueExchange(String key, String originalKey) => store.enqueueLocalSale(
        key,
        PendingSaleSyncService.exchangePayload(payload(key), originalKey, {'items': [{'lineIndex': 0, 'qty': 1}], 'reasonCode': 'wrong_item'}),
        deviceShort: 'DEV',
        buildReceipt: receiptFor,
      );

  test('a queued exchange carries the original key and the return leg, and is stored like any queue row', () async {
    await queueExchange('ex1', 'sale1');
    final row = (await store.dueBatch(now: now)).single;
    expect(row.payload['exchange'], {'originalKey': 'sale1', 'return': {'items': [{'lineIndex': 0, 'qty': 1}], 'reasonCode': 'wrong_item'}});
    expect(row.payload['offline'], true);
    expect(row.provisionalNumber, isNotNull);
  });

  test('replay order: the original sale first, then the exchange — and the exchange goes alone, not in the sales batch', () async {
    final order = <String>[];
    await queueSale('sale1');
    await queueExchange('ex1', 'sale1');
    await queueSale('sale2');
    when(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((i) async {
      order.add('sale:${(i.positionalArguments[0] as Map)['idempotencyKey']}');
      return _ok;
    });
    when(() => repo.submitRawExchange(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((i) async {
      order.add('exchange:${(i.positionalArguments[0] as Map)['idempotencyKey']}');
      return _ok;
    });
    await svc.syncNow();
    expect(order, ['sale:sale1', 'exchange:ex1', 'sale:sale2']);
    expect(await store.countPending(), 0);
    verifyNever(() => repo.submitRawSalesBatch(any()));
  });

  test('the original is not on the server yet → the exchange WAITS with a backoff (stays pending, not failed), and goes through later', () async {
    await queueExchange('ex1', 'sale1');
    var calls = 0;
    when(() => repo.submitRawExchange(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => ++calls == 1 ? _wait : _ok);
    await svc.syncNow();
    expect(await store.countPending(), 1);
    expect(await store.countFailed(), 0);
    now = now.add(const Duration(minutes: 20));
    await svc.syncNow();
    expect(await store.countPending(), 0);
    expect(calls, 2);
  });

  test('a definite "no" from the server parks the exchange for a manager, with the reason', () async {
    await queueExchange('ex1', 'sale1');
    when(() => repo.submitRawExchange(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => _no);
    await svc.syncNow();
    expect(await store.countFailed(), 1);
    final row = (await store.attentionRows()).single;
    expect(row.errorMessage, 'Return window closed');
    expect(row.errorCode, 'RETURN_WINDOW_CLOSED');
  });

  test('queueing the same exchange key twice makes ONE row (idempotent)', () async {
    await queueExchange('ex1', 'sale1');
    await queueExchange('ex1', 'sale1');
    expect(await store.countPending(), 1);
  });
}
