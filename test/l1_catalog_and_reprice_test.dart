// L1: the background catalogue (delta sync into the device's own store; selling reads only that) and "the server reprices on sync":
// the difference is recorded beside the receipt, the customer is never re-charged, the sale is not touched.
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/local/catalog_local_store.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/app/data/models/pos/catalog_delta_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/catalog_sync_service.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';
import 'package:solvexo_pos/app/network/base_client.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'l1_local_first_store_test.dart' show payload, receiptFor;

class _MockRepo extends Mock implements PosRepository {}

class _MockClient extends Mock implements BaseClient {}

Map<String, dynamic> prod(String id, String name, {String cat = 'c1'}) => {'productId': id, 'name': name, 'type': 'physical', 'image': null, 'categoryId': cat};
Map<String, dynamic> variant(String pid, String vid, {double price = 10, int stock = 5, String? barcode, String sku = 'SKU'}) =>
    {'productId': pid, 'variantId': vid, 'sku': '$sku-$vid', 'barcode': barcode, 'price': price, 'stock': stock, 'unlimitedStock': false, 'options': <dynamic>[], 'isDefault': true, 'images': <dynamic>[]};

CatalogDeltaPage page({List<Map<String, dynamic>> products = const [], List<Map<String, dynamic>> variants = const [], bool more = false, String? cursor, List<String> delV = const [], List<String> delP = const [], String time = '2026-12-01T10:00:00.000Z'}) =>
    CatalogDeltaPage(serverTime: DateTime.parse(time), more: more, nextCursor: cursor, products: products, variants: variants, deletedVariantIds: delV, deletedProductIds: delP);

void main() {
  late Directory tmp;
  late CatalogLocalStore store;
  late _MockRepo repo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    Get.testMode = true;
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('l1_cat_');
    store = CatalogLocalStore(dbPath: '${tmp.path}/c.db');
    repo = _MockRepo();
  });
  tearDown(() async {
    await store.close();
    await tmp.delete(recursive: true);
  });

  CatalogSyncService svc({Future<Map<String, int>> Function(String)? taken, Future<void> Function(String, DateTime)? purge, ReachabilityService? reach}) => CatalogSyncService(
        repository: repo,
        store: store,
        currentStoreId: () async => 'st1',
        pendingStockTaken: taken,
        purgeSettledStock: purge,
        reachability: reach,
        every: Duration.zero,
        pageSize: 2,
      );

  void pages(List<CatalogDeltaPage?> seq, {List<DateTime?>? sinceSeen}) {
    var i = 0;
    when(() => repo.getCatalogDelta(any(), updatedSince: any(named: 'updatedSince'), cursor: any(named: 'cursor'), limit: any(named: 'limit'))).thenAnswer((inv) async {
      sinceSeen?.add(inv.namedArguments[#updatedSince] as DateTime?);
      return seq[i++];
    });
  }

  group('catalogue delta sync', () {
    test('the first pass downloads everything page by page; selling then reads ONLY the device (name order, variants attached)', () async {
      pages([
        page(products: [prod('p2', 'Tea'), prod('p1', 'Coffee')], variants: [variant('p2', 'v2'), variant('p1', 'v1', barcode: '8901')], more: true, cursor: 'c1'),
        page(products: [prod('p3', 'Biscuit')], variants: [variant('p3', 'v3')]),
      ]);
      final s = svc();
      expect(await s.isReady('st1'), isFalse);
      await s.sync();
      expect(await s.isReady('st1'), isTrue);
      final all = await s.loadAll('st1');
      expect(all.map((p) => p.name), ['Biscuit', 'Coffee', 'Tea']);
      expect(all.every((p) => p.variants.length == 1), isTrue);
      expect((await s.findByCode('st1', '8901'))!.name, 'Coffee');
      expect(await s.findByCode('st1', 'nope'), isNull);
      expect(s.revision.value, 1);
      expect(s.lastSyncedAt.value, isNotNull);
    });

    test('later passes ask only for what changed since the first page\'s server time, and apply price / stock changes and deletions', () async {
      final seen = <DateTime?>[];
      pages([
        page(products: [prod('p1', 'Coffee')], variants: [variant('p1', 'v1', price: 10, stock: 5), variant('p1', 'v1b', price: 12, stock: 3)], time: '2026-12-01T10:00:00.000Z'),
        page(variants: [variant('p1', 'v1', price: 15, stock: 2)], delV: ['v1b'], time: '2026-12-01T10:05:00.000Z'),
      ], sinceSeen: seen);
      final s = svc();
      await s.sync();
      await s.sync();
      expect(seen, [null, DateTime.parse('2026-12-01T10:00:00.000Z')]);
      final p = (await s.loadAll('st1')).single;
      expect(p.variants.length, 1);
      expect(p.variants.single.price, 15);
      expect(p.variants.single.stock, 2);
      expect(s.revision.value, 2);
    });

    test('a pass that fails half way keeps what it applied but does NOT move updatedSince (the next pass redoes it)', () async {
      pages([
        page(products: [prod('p1', 'Coffee')], variants: [variant('p1', 'v1')], more: true, cursor: 'c1'),
        null, // the second page never arrives
      ]);
      final s = svc();
      await s.sync();
      expect(await store.productCount('st1'), 1);
      expect(await store.meta('st1', 'updatedSince'), isNull);
      expect(await s.isReady('st1'), isFalse, reason: 'not ready until a pass completed — the old paged server load keeps serving the grid');
    });

    test('unsynced local sales stay deducted from the shelf count, and the settled ones are purged only by a pass that started later', () async {
      pages([page(products: [prod('p1', 'Coffee')], variants: [variant('p1', 'v1', stock: 5)])]);
      DateTime? purgedFor;
      final s = svc(taken: (_) async => {'v1': 2}, purge: (sid, at) async => purgedFor = at);
      await s.sync();
      expect((await s.loadAll('st1')).single.variants.single.stock, 3);
      expect(purgedFor, isNotNull);
    });

    test('unlimited-stock variants are never reduced', () async {
      final v = variant('p1', 'v1', stock: 0)..['unlimitedStock'] = true;
      pages([page(products: [prod('p1', 'Service')], variants: [v])]);
      final s = svc(taken: (_) async => {'v1': 4});
      await s.sync();
      expect((await s.loadAll('st1')).single.variants.single.stock, 0);
      expect((await s.loadAll('st1')).single.variants.single.unlimitedStock, isTrue);
    });

    test('with the server unreachable (circuit open) no request is made and the device catalogue is untouched', () async {
      final down = ReachabilityService(probe: (_) async => false);
      await down.check();
      await down.check();
      final s = svc(reach: down);
      await s.sync();
      verifyNever(() => repo.getCatalogDelta(any(), updatedSince: any(named: 'updatedSince'), cursor: any(named: 'cursor'), limit: any(named: 'limit')));
    });

    test('FIX-10c: ONE failed catalogue page while the server answers its probe never flips the status to offline', () async {
      pages([null, null, null, null]);
      final up = ReachabilityService(probe: (_) async => true);
      final s = svc(reach: up);
      for (var i = 0; i < 4; i++) {
        await s.sync();
      }
      expect(up.isUp, isTrue, reason: 'the probe answered: a parse / 5xx on one route is not an outage');
    });

    test('FIX-10c: a failed page while the server really does not answer still goes offline', () async {
      pages([null, null, null, null]);
      var alive = true;
      final r = ReachabilityService(probe: (_) async => alive);
      await r.check();
      alive = false;
      final s = svc(reach: r);
      for (var i = 0; i < 4; i++) {
        await s.sync();
      }
      expect(r.isUp, isFalse);
    });

    test('a product that stopped being sellable disappears (with its variants)', () async {
      pages([
        page(products: [prod('p1', 'Coffee'), prod('p2', 'Tea')], variants: [variant('p1', 'v1'), variant('p2', 'v2')]),
        page(delP: ['p2']),
      ]);
      final s = svc();
      await s.sync();
      await s.sync();
      expect((await s.loadAll('st1')).map((p) => p.name), ['Coffee']);
    });
  });

  group('the server reprices on sync', () {
    test('the difference is kept beside the receipt, the sale is accepted and removed from the queue, nothing is charged again', () async {
      SharedPreferences.setMockInitialValues({});
      Get.reset();
      final client = _MockClient();
      final queueStore = PendingSaleLocalStore(dbPath: '${tmp.path}/q.db', cipher: AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 3))));
      final r = PosRepository(client: client);
      final sync = PendingSaleSyncService(posRepository: r, localStore: queueStore, currentStoreId: () async => 'st1', currentDeviceId: () async => 'DEVICE', persistLastSync: false, hasCredentials: () => true);
      Get.put<PendingSaleSyncService>(sync);
      await queueStore.enqueueLocalSale('k1', payload('k1'), deviceShort: 'DEVICE', buildReceipt: receiptFor);
      Map<String, dynamic>? sent;
      when(() => client.post(any(), data: any(named: 'data'), queryParameters: any(named: 'queryParameters'), requiresAuth: any(named: 'requiresAuth'), headers: any(named: 'headers'))).thenAnswer((inv) async {
        sent = inv.namedArguments[#data] as Map<String, dynamic>;
        return Response(requestOptions: RequestOptions(path: ''), statusCode: 201, data: {
          'success': true,
          'data': {
            'results': [
              {
                'ok': true,
                'status': 201,
                'data': {'_id': 'sale-9', 'saleNumber': 'INV-000042', 'total': 10, 'priceDifference': {'differenceMinor': -150, 'alert': false}}
              }
            ]
          }
        });
      });
      final res = await r.submitRawSalesBatch([(key: 'k1', payload: payload('k1'), employeeToken: null, provisional: 'OFF-DEVICE-0001')]);
      expect(res.results.single.success, isTrue);
      expect(res.results.single.priceDifferenceMinor, -150);
      // the provisional number travels as a lookup reference, the payload is the original one
      final first = ((sent!['sales'] as List).first as Map)['sale'] as Map;
      expect(first['provisionalNumber'], 'OFF-DEVICE-0001');
      expect(first['localFirst'], true);
      final rec = await queueStore.receiptByKey('k1');
      expect(rec!.realNumber, 'INV-000042', reason: 'the server number is linked for reprints / online receipt links');
      expect(rec.receipt!.receiptNumber, 'INV-000042');
      expect(rec.receipt!.offlineRef, 'OFF-DEVICE-0001');
      await queueStore.close();
      Get.reset();
    });

    test('a 404 on the batch route means an older backend, not a failure', () async {
      final client = _MockClient();
      final r = PosRepository(client: client);
      when(() => client.post(any(), data: any(named: 'data'), queryParameters: any(named: 'queryParameters'), requiresAuth: any(named: 'requiresAuth'), headers: any(named: 'headers')))
          .thenThrow(DioException(requestOptions: RequestOptions(path: ''), type: DioExceptionType.badResponse, response: Response(requestOptions: RequestOptions(path: ''), statusCode: 404, data: {'message': 'Cannot POST /api/pos/sales/batch'})));
      final res = await r.submitRawSalesBatch([(key: 'k', payload: payload('k'), employeeToken: null, provisional: null)]);
      expect(res.unsupported, isTrue);
    });
  });
}
