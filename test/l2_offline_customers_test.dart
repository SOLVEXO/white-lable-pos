// L2.1 offline customers: delta cache (sealed, searchable), customers added offline (dedupe by phone, sent later, local id mapped), a sale that names a
// local customer is rewritten / waits, and the picker lists the local copy offline.
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:solvexo_pos/app/data/local/customer_local_store.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart';
import 'package:solvexo_pos/app/data/local/pos_g3_caches.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/app/data/local/sealed_text.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/customer_sync_service.dart';
import 'package:solvexo_pos/app/data/services/network_status_service.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_customer_models.dart';
import 'package:solvexo_pos/app/modules/pos_customers/controllers/customer_form_controller.dart';
import 'package:solvexo_pos/app/modules/pos_customers/controllers/customer_list_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'l1_local_first_store_test.dart' show payload, receiptFor;

class _MockRepo extends Mock implements PosRepository {}

AesGcmQueueCipher _cipher() => AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 9)));
Map<String, dynamic> _row(String id, String name, {String? phone, String? book, int? credit, int points = 0, bool deleted = false}) =>
    deleted ? {'id': id, 'deleted': true} : {'id': id, 'deleted': false, 'name': name, 'phone': phone, 'priceBookId': book, 'creditBalanceMinor': credit, 'loyaltyPoints': points};

void main() {
  late Directory tmp;
  late CustomerLocalStore store;
  late _MockRepo repo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    Get.testMode = true;
  });
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('l2_cust_');
    store = CustomerLocalStore(dbPath: '${tmp.path}/c.db', sealed: SealedText(cipher: _cipher()));
    repo = _MockRepo();
    when(() => repo.lastErrorCode).thenReturn(null);
  });
  tearDown(() async {
    await store.close();
    await tmp.delete(recursive: true);
  });

  group('local copy', () {
    test('delta pages upsert and drop tombstones; search by name / phone / e-mail; last-known balances and price book kept', () async {
      await store.applyPage('st1', [_row('c1', 'Ayesha Khan', phone: '03001234567', book: 'bk1', credit: 5000, points: 40), _row('c2', 'Bilal', phone: '03111111111')], cursor: 'k1');
      expect(await store.cursor('st1'), 'k1');
      expect((await store.search('st1', 'ayesha')).single.priceBookId, 'bk1');
      final a = (await store.search('st1', '0300123')).single;
      expect([a.creditBalanceMinor, a.loyaltyPoints], [5000, 40]);
      await store.applyPage('st1', [_row('c1', 'Ayesha K.', phone: '03001234567'), _row('c2', '', deleted: true)], cursor: 'k2');
      expect((await store.search('st1', '')).map((c) => c.name), ['Ayesha K.']);
      expect(await store.search('other', 'ayesha'), isEmpty);
    });

    test('nothing readable is on disk: names and phones are sealed', () async {
      await store.applyPage('st1', [_row('c1', 'Zubaida Unique', phone: '03005550123')]);
      await store.close();
      final bytes = await File('${tmp.path}/c.db').readAsBytes();
      final text = String.fromCharCodes(bytes);
      expect(text.contains('Zubaida'), isFalse);
      expect(text.contains('03005550123'), isFalse);
      // …and a fresh object over the same file reads it back
      final again = CustomerLocalStore(dbPath: '${tmp.path}/c.db', sealed: SealedText(cipher: _cipher()));
      expect((await again.search('st1', 'zubaida')).single.phone, '03005550123');
      await again.close();
    });

    test('a customer added offline: shown first, same phone returns the SAME person (synced or waiting), local id kept', () async {
      await store.applyPage('st1', [_row('c1', 'Ayesha', phone: '03001234567')]);
      final dup = await store.queueNew('st1', {'name': 'Ayesha again', 'phone': '0300 123 4567'});
      expect([dup.id, dup.existing], ['c1', true]);
      final n = await store.queueNew('st1', {'name': 'New Person', 'phone': '03009998888'}, newId: () => 'local:1');
      expect(n.id, 'local:1');
      expect((await store.queueNew('st1', {'name': 'Again', 'phone': '03009998888'})).id, 'local:1');
      expect((await store.search('st1', '')).first.id, 'local:1');
      expect(await store.pendingCount('st1'), 1);
    });
  });

  group('sync service', () {
    CustomerSyncService svc() => CustomerSyncService(repository: repo, store: store);

    test('pull follows the cursor page by page and stores them; a later pull asks only from the saved cursor', () async {
      when(() => repo.customersDelta('st1', cursor: null)).thenAnswer((_) async => (items: [_row('c1', 'A')], nextCursor: 'k1', hasMore: true));
      when(() => repo.customersDelta('st1', cursor: 'k1')).thenAnswer((_) async => (items: [_row('c2', 'B')], nextCursor: 'k2', hasMore: false));
      expect(await svc().pull('st1'), isTrue);
      expect(await store.count('st1'), 2);
      when(() => repo.customersDelta('st1', cursor: 'k2')).thenAnswer((_) async => (items: [_row('c2', '', deleted: true)], nextCursor: 'k3', hasMore: false));
      await svc().pull('st1');
      expect(await store.count('st1'), 1);
      verify(() => repo.customersDelta('st1', cursor: 'k2')).called(1);
    });

    test('no answer from the server: pull/push report false and keep everything', () async {
      when(() => repo.customersDelta(any(), cursor: any(named: 'cursor'))).thenAnswer((_) async => null);
      await store.queueNew('st1', {'name': 'Waiting'}, newId: () => 'local:w');
      when(() => repo.createPosCustomer('st1', any())).thenAnswer((_) async => (success: false, message: null, code: null, customer: null));
      expect(await svc().sync('st1'), isFalse);
      expect(await store.pendingCount('st1'), 1);
    });

    test('push sends waiting customers oldest first; the server id is remembered against the local id (a server dedupe by phone is just the existing person)', () async {
      await store.queueNew('st1', {'name': 'One', 'phone': '03001'.padRight(11, '1')}, newId: () => 'local:1');
      await store.queueNew('st1', {'name': 'Two'}, newId: () => 'local:2');
      final sent = <String>[];
      when(() => repo.createPosCustomer('st1', any())).thenAnswer((i) async {
        final f = i.positionalArguments[1] as Map<String, dynamic>;
        sent.add(f['name'] as String);
        return (success: true, message: null, code: null, customer: PosCustomer(id: 'srv-${sent.length}', kind: 'pos', name: f['name'] as String));
      });
      expect(await svc().push('st1'), isTrue);
      expect(sent, ['One', 'Two']);
      expect(await store.serverIdFor('local:1'), 'srv-1');
      expect(await store.pendingCount('st1'), 0);
      expect((await store.search('st1', 'two')).single.id, 'srv-2');
      expect(await svc().serverId('local:2'), 'srv-2');
      expect(await svc().serverId('plain-id'), 'plain-id');
    });
  });

  group('a sale that names a customer made on this till', () {
    late PendingSaleLocalStore sales;
    late _MockRepo salesRepo;
    late PendingSaleSyncService q;
    final sentIds = <String?>[];
    setUp(() async {
      sales = PendingSaleLocalStore(dbPath: '${tmp.path}/q.db', cipher: _cipher());
      salesRepo = _MockRepo();
      sentIds.clear();
      ServerCapabilities.releaseTwo.value = false;
      when(() => salesRepo.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((i) async {
        sentIds.add((i.positionalArguments[0] as Map)['customerId'] as String?);
        return (success: true, connectivityError: false, retryable: false, message: null, code: null);
      });
      q = PendingSaleSyncService(
        posRepository: salesRepo,
        localStore: sales,
        currentStoreId: () async => 'st1',
        currentDeviceId: () async => 'DEV',
        clock: () => DateTime(2026, 12, 1, 12),
        persistLastSync: false,
        hasCredentials: () => true,
        customerIdMapper: CustomerSyncService(repository: repo, store: store).serverId,
      );
    });
    tearDown(() async {
      q.onClose();
      await sales.close();
      ServerCapabilities.releaseTwo.value = null;
    });

    test('the customer is not on the server yet → the sale WAITS (not failed); once sent, the sale goes with the server id', () async {
      await store.queueNew('st1', {'name': 'New'}, newId: () => 'local:9');
      await sales.enqueueLocalSale('s1', {...payload('s1'), 'customerId': 'local:9'}, deviceShort: 'DEV', buildReceipt: receiptFor);
      await q.syncNow();
      expect(sentIds, isEmpty);
      expect(await sales.countPending(), 1);
      expect(await sales.countFailed(), 0);
      await store.markSent('st1', 'local:9', const PosCustomer(id: 'srv-9', kind: 'pos', name: 'New'));
      await q.syncNow(ignoreBackoff: true);
      expect(sentIds, ['srv-9']);
      expect(await sales.countPending(), 0);
    });

    test('the server refused that customer for good → the sale still goes, without the link (money is never held for a customer record)', () async {
      await store.queueNew('st1', {'name': 'Bad Phone'}, newId: () => 'local:8');
      await store.markError('local:8', 'Enter the phone number with digits only');
      await sales.enqueueLocalSale('s1', {...payload('s1'), 'customerId': 'local:8', 'customerName': 'Bad Phone'}, deviceShort: 'DEV', buildReceipt: receiptFor);
      await q.syncNow();
      expect(sentIds, [null]);
      expect(await sales.countPending(), 0);
    });
  });

  group('screens logic', () {
    test('the picker lists the local copy when the server cannot be reached (as of the last sync), including customers waiting to be sent', () async {
      await store.applyPage('st1', [_row('c1', 'Ayesha', phone: '03001234567')]);
      await store.queueNew('st1', {'name': 'Waiting Wali'}, newId: () => 'local:w');
      when(() => repo.searchPosCustomers('st1', any())).thenAnswer((_) async => null);
      final c = CustomerListController(repository: repo, local: store, storeId: 'st1', cache: CustomerCache());
      await c.search('');
      expect(c.items.map((e) => e.name), ['Waiting Wali', 'Ayesha']);
      expect(c.asOf.value, isNotNull);
      await c.search('ayes');
      expect(c.items.single.id, 'c1');
    });

    test('add customer while offline saves it on the till and returns it for the sale; editing offline is refused', () async {
      Get.put<NetworkStatusService>(NetworkStatusService()..isOnline.value = false);
      addTearDown(Get.reset);
      final f = CustomerFormController(repository: repo, storeId: 'st1', local: store)
        ..name.value = 'Counter Cust'
        ..phone.value = '03007654321';
      final saved = await f.submit();
      expect(CustomerLocalStore.isLocalId(saved?.id), isTrue);
      expect((await store.search('st1', 'counter')).single.id, saved!.id);
      verifyNever(() => repo.createPosCustomer(any(), any()));
      final edit = CustomerFormController(existing: saved, repository: repo, storeId: 'st1', local: store)..name.value = 'Changed';
      expect(await edit.submit(), isNull);
      expect(edit.error.value, contains('Needs internet'));
    });
  });
}
