// L3: online orders in the POS — local cache (offline list), queued idempotent stage changes, refusals, cancel needs internet, scan/lookup,
// packing slip, new-order badge, and the tab's visibility by server capability.
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/local/online_order_local_store.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/app/data/local/sealed_text.dart';
import 'package:solvexo_pos/app/data/models/pos/online_order_models.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/modules/pos_online_orders/controllers/online_orders_controller.dart';
import 'package:solvexo_pos/utils/packing_slip.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MockRepo extends Mock implements PosRepository {}

typedef _W = ({bool success, bool connectivityError, bool retryable, String? code, String? message, Map<String, dynamic>? data});
_W _ok([Map<String, dynamic>? d]) => (success: true, connectivityError: false, retryable: false, code: null, message: null, data: d);
_W _offline() => (success: false, connectivityError: true, retryable: false, code: null, message: null, data: null);
_W _refused(String m) => (success: false, connectivityError: false, retryable: false, code: 'PAYMENT_NOT_COLLECTED', message: m, data: null);

Map<String, dynamic> _row(String id, String number, String stage, {String type = 'pickup', String at = '2026-12-22T10:00:00.000Z'}) => {
  'id': id, 'orderNumber': number, 'type': type, 'stage': stage, 'total': 30.0, 'isPaid': true, 'updatedAt': at, 'createdAt': at, 'customerName': 'Sara', 'customerPhone': '0300',
  'items': [{'itemId': 'i1', 'name': 'Tea', 'qty': 2, 'price': 15.0, 'total': 30.0}],
};

typedef _Page = ({List<Map<String, dynamic>> items, String? nextCursor, bool hasMore, int newCount});

void main() {
  late Directory tmp;
  late OnlineOrderLocalStore store;
  late _MockRepo repo;
  late OnlineOrderSyncService sync;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features.assignAll({'onlineOrders'});
    tmp = await Directory.systemTemp.createTemp('l3_oo_');
    store = OnlineOrderLocalStore(dbPath: '${tmp.path}/o.db', sealed: SealedText(cipher: AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 5)))));
    repo = _MockRepo();
    sync = OnlineOrderSyncService(repository: repo, store: store, storeId: () async => 'st1');
  });

  tearDown(() async {
    await store.close();
    await tmp.delete(recursive: true);
    ServerCapabilities.releaseTwo.value = null;
    ServerCapabilities.features.clear();
  });

  void serve(List<Map<String, dynamic>> rows) {
    when(() => repo.onlineOrdersDelta('st1', cursor: any(named: 'cursor'))).thenAnswer((_) async => (items: rows, nextCursor: 'c1', hasMore: false, newCount: 0) as _Page);
  }

  test('pull stores orders, the badge counts new ones, and the list stays readable with the server gone', () async {
    serve([_row('a', 'ORD-1', 'new'), _row('b', 'ORD-2', 'preparing')]);
    expect(await sync.pull('st1'), isTrue);
    await sync.refreshCounts();
    expect(sync.newCount.value, 1);
    // server unreachable now
    when(() => repo.onlineOrdersDelta('st1', cursor: any(named: 'cursor'))).thenAnswer((_) async => null);
    expect(await sync.pull('st1'), isFalse);
    final all = await store.all('st1');
    expect(all.map((o) => o.orderNumber).toSet(), {'ORD-1', 'ORD-2'});
    expect(await store.syncedAt('st1'), isNotNull);
  });

  test('an order that arrives after the first pull is announced; the backlog is not', () async {
    serve([_row('a', 'ORD-1', 'new')]);
    await sync.pull('st1');
    expect(sync.arrivals.value, 0);
    serve([_row('c', 'ORD-3', 'new')]);
    await sync.pull('st1');
    expect(sync.arrivals.value, 1);
    expect(sync.lastArrivalCount.value, 1);
  });

  test('a stage change made offline shows at once, is queued, and is sent once with its idempotency key when the server is back', () async {
    serve([_row('a', 'ORD-1', 'new')]);
    await sync.pull('st1');
    when(() => repo.onlineOrderStage('st1', 'a', stage: any(named: 'stage'), requestId: any(named: 'requestId'), collectMethod: any(named: 'collectMethod'), reason: any(named: 'reason'))).thenAnswer((_) async => _offline());
    final o = (await store.byNumber('st1', 'ORD-1'))!;
    final r = await sync.changeStage(o, OnlineStage.preparing);
    expect(r.result, StageResult.queued);
    expect((await store.byNumber('st1', 'ORD-1'))!.stage, OnlineStage.preparing);
    await sync.flush('st1');
    expect(await store.waitingCount('st1'), 1);
    final sent = <String>[];
    when(() => repo.onlineOrderStage('st1', 'a', stage: any(named: 'stage'), requestId: any(named: 'requestId'), collectMethod: any(named: 'collectMethod'), reason: any(named: 'reason'))).thenAnswer((i) async {
      sent.add(i.namedArguments[#requestId] as String);
      return _ok(_row('a', 'ORD-1', 'preparing'));
    });
    expect(await sync.flush('st1'), isTrue);
    expect(await store.waitingCount('st1'), 0);
    expect(sent.length, 1);
    expect(sent.single, isNotEmpty);
  });

  test('queued changes go out in order; a connectivity failure keeps the order of the rest', () async {
    serve([_row('a', 'ORD-1', 'new')]);
    await sync.pull('st1');
    final calls = <String>[];
    when(() => repo.onlineOrderStage('st1', 'a', stage: any(named: 'stage'), requestId: any(named: 'requestId'), collectMethod: any(named: 'collectMethod'), reason: any(named: 'reason'))).thenAnswer((i) async {
      calls.add(i.namedArguments[#stage] as String);
      return _offline();
    });
    var o = (await store.byNumber('st1', 'ORD-1'))!;
    o = (await sync.changeStage(o, OnlineStage.preparing)).order!;
    await sync.changeStage(o, OnlineStage.ready);
    calls.clear();
    await sync.flush('st1');
    expect(calls, ['preparing']); // stops at the first unreachable, keeps ready behind it
    expect(await store.waitingCount('st1'), 2);
  });

  test('a refused queued change is reported once, dropped, and the next pull restores the server\'s truth', () async {
    serve([_row('a', 'ORD-1', 'ready')]);
    await sync.pull('st1');
    when(() => repo.onlineOrderStage('st1', 'a', stage: any(named: 'stage'), requestId: any(named: 'requestId'), collectMethod: any(named: 'collectMethod'), reason: any(named: 'reason'))).thenAnswer((_) async => _refused('Payment was not collected'));
    final o = (await store.byNumber('st1', 'ORD-1'))!;
    await sync.changeStage(o, OnlineStage.handedOver); // also kicks a background sync
    await sync.sync();
    await sync.flush('st1');
    expect(sync.failures, isNotEmpty);
    expect(sync.failures.first, contains('Payment was not collected'));
    expect(await store.waitingCount('st1'), 0);
    serve([{..._row('a', 'ORD-1', 'ready'), 'updatedAt': '2026-12-22T11:00:00.000Z'}]);
    await sync.pull('st1');
    expect((await store.byNumber('st1', 'ORD-1'))!.stage, OnlineStage.ready);
  });

  test('cancelling needs the server: offline gives a clear message and changes nothing', () async {
    serve([_row('a', 'ORD-1', 'new')]);
    await sync.pull('st1');
    when(() => repo.onlineOrderStage('st1', 'a', stage: 'cancelled', requestId: any(named: 'requestId'), reason: any(named: 'reason'), approverToken: any(named: 'approverToken'))).thenAnswer((_) async => _offline());
    final o = (await store.byNumber('st1', 'ORD-1'))!;
    final r = await sync.changeStage(o, OnlineStage.cancelled, reason: 'no stock');
    expect(r.result, StageResult.needsInternet);
    expect(r.message, contains('internet'));
    expect((await store.byNumber('st1', 'ORD-1'))!.stage, OnlineStage.newOrder);
    expect(await store.waitingCount('st1'), 0);
  });

  test('scan / search: the QR payload SVXO:<number> finds the local copy offline; unknown goes to the server', () async {
    serve([_row('a', 'ORD-77', 'ready')]);
    await sync.pull('st1');
    final c = OnlineOrdersController(sync: sync, repository: repo, storeId: () async => 'st1');
    expect((await c.find('SVXO:ORD-77'))?.id, 'a');
    expect((await c.find('ord-77'))?.id, 'a');
    when(() => repo.onlineOrderLookup('st1', 'ORD-99')).thenAnswer((_) async => _row('z', 'ORD-99', 'new'));
    expect((await c.find('ORD-99'))?.id, 'z');
    when(() => repo.onlineOrderLookup('st1', 'ORD-00')).thenAnswer((_) async => null);
    expect(await c.find('ORD-00'), isNull);
    expect(c.message.value, contains('not found'));
  });

  test('controller filters: active hides finished, search by number/name, "done" lists finished', () async {
    serve([_row('a', 'ORD-1', 'new'), _row('b', 'ORD-2', 'handed_over'), _row('c', 'ORD-3', 'ready')]);
    await sync.pull('st1');
    final c = OnlineOrdersController(sync: sync, repository: repo, storeId: () async => 'st1');
    await c.load();
    expect(c.shown.map((o) => o.orderNumber), ['ORD-1', 'ORD-3']);
    c.filter.value = 'done';
    expect(c.shown.map((o) => o.orderNumber), ['ORD-2']);
    c.filter.value = 'active';
    c.query.value = 'sara';
    expect(c.shown.length, 2);
    c.query.value = 'ord-3';
    expect(c.shown.single.orderNumber, 'ORD-3');
  });

  test('packing slip carries order, customer, address/pickup and items without prices', () {
    final o = OnlineOrder.fromJson({..._row('a', 'ORD-5', 'preparing', type: 'local_delivery'), 'address': 'House 5, Lahore'});
    final text = packingSlipLines(o, 32, storeName: 'Shop').map((l) => l.text).join('\n');
    expect(text, contains('PACKING SLIP'));
    expect(text, contains('ORD-5'));
    expect(text, contains('Sara'));
    expect(text, contains('House 5, Lahore'));
    expect(text, contains('Tea'));
    expect(text, isNot(contains('15.0')));
  });

  test('the feature is off unless the server lists onlineOrders (older server: nothing shown)', () {
    expect(OnlineOrderSyncService.supported, isTrue);
    ServerCapabilities.features.clear();
    expect(OnlineOrderSyncService.supported, isFalse);
    ServerCapabilities.features.assignAll({'onlineOrders'});
    ServerCapabilities.releaseTwo.value = false;
    expect(OnlineOrderSyncService.supported, isFalse);
  });


  group('L3.4 courier orders', () {
    OnlineOrder ship(String stage) =>
        OnlineOrder.fromJson(_row('s', 'ORD-9', stage, type: 'ship'));

    test(
      'courier flow: new → packing → ready to ship → shipped → delivered, in the courier\'s words',
      () {
        final o = ship('new');
        expect(o.typeLabel, 'Courier');
        expect(o.nextStages, [
          OnlineStage.preparing,
          OnlineStage.ready,
          OnlineStage.outForDelivery,
          OnlineStage.delivered,
        ]);
        expect(
          [for (final s in o.nextStages) o.stageLabel(s)],
          ['Packing', 'Ready to ship', 'Shipped', 'Delivered'],
        );
        expect(ship('ready').nextStages, [
          OnlineStage.outForDelivery,
          OnlineStage.delivered,
        ]);
        // other types keep their own words and flow
        final p = OnlineOrder.fromJson(_row('p', 'ORD-1', 'preparing'));
        expect(p.stageLabel(), 'Preparing');
        expect(p.nextStages, [OnlineStage.ready, OnlineStage.handedOver]);
      },
    );

    test(
      'the type filter shows All / Pickup / Local delivery / Courier',
      () async {
        serve([
          _row('a', 'ORD-1', 'new'),
          _row('b', 'ORD-2', 'new', type: 'local_delivery'),
          _row('c', 'ORD-3', 'new', type: 'ship'),
        ]);
        await sync.pull('st1');
        final ctl = OnlineOrdersController(
          sync: sync,
          repository: repo,
          storeId: () async => 'st1',
        );
        await ctl.load();
        expect(ctl.shown.length, 3);
        ctl.typeFilter.value = 'ship';
        expect(ctl.shown.map((o) => o.orderNumber), ['ORD-3']);
        ctl.typeFilter.value = 'pickup';
        expect(ctl.shown.map((o) => o.orderNumber), ['ORD-1']);
        ctl.typeFilter.value = 'local_delivery';
        expect(ctl.shown.map((o) => o.orderNumber), ['ORD-2']);
      },
    );

    test(
      'shipping sends the optional courier name and tracking number, also from the offline queue',
      () async {
        serve([_row('s', 'ORD-9', 'ready', type: 'ship')]);
        await sync.pull('st1');
        Map<String, String>? got;
        when(
          () => repo.onlineOrderStage(
            'st1',
            's',
            stage: any(named: 'stage'),
            requestId: any(named: 'requestId'),
            collectMethod: any(named: 'collectMethod'),
            reason: any(named: 'reason'),
            tracking: any(named: 'tracking'),
          ),
        ).thenAnswer((_) async => _offline());
        final o = (await store.byNumber('st1', 'ORD-9'))!;
        await sync.changeStage(
          o,
          OnlineStage.outForDelivery,
          tracking: {'carrier': 'TCS', 'trackingNumber': 'T123'},
        );
        expect((await store.queue('st1')).single.tracking, {
          'carrier': 'TCS',
          'trackingNumber': 'T123',
        });
        when(
          () => repo.onlineOrderStage(
            'st1',
            's',
            stage: any(named: 'stage'),
            requestId: any(named: 'requestId'),
            collectMethod: any(named: 'collectMethod'),
            reason: any(named: 'reason'),
            tracking: any(named: 'tracking'),
          ),
        ).thenAnswer((i) async {
          got = i.namedArguments[#tracking] as Map<String, String>?;
          return _ok(_row('s', 'ORD-9', 'out_for_delivery', type: 'ship'));
        });
        expect(await sync.flush('st1'), isTrue);
        expect(got, {'carrier': 'TCS', 'trackingNumber': 'T123'});
      },
    );

    test('the packing slip prints for a courier order too', () {
      final lines = packingSlipLines(ship('preparing'), 32);
      expect(lines.map((l) => l.toString()).join(' '), isNotEmpty);
    });

    test(
      'switching on courierOrders re-reads the orders once; an older server keeps its cursor',
      () async {
        final cursors = <String?>[];
        when(
          () => repo.onlineOrdersDelta('st1', cursor: any(named: 'cursor')),
        ).thenAnswer((i) async {
          cursors.add(i.namedArguments[#cursor] as String?);
          return (
                items: <Map<String, dynamic>>[],
                nextCursor: 'c1',
                hasMore: false,
                newCount: 0,
              )
              as _Page;
        });
        await sync.pull('st1'); // old server: scope "own"
        await sync.pull('st1');
        expect(cursors, [null, 'c1']);
        ServerCapabilities.features.add('courierOrders');
        await sync.pull(
          'st1',
        ); // the server learned courierOrders: start over once
        await sync.pull('st1');
        expect(cursors, [null, 'c1', null, 'c1']);
      },
    );

    test('shipping details (courier, number, when, who) come from the row, survive the local copy, and a cancel shows the refund note', () async {
      final row = _row('s', 'ORD-9', 'out_for_delivery', type: 'ship')..['shipping'] = {'carrier': 'TCS', 'trackingNumber': 'T-9', 'shippedAt': '2026-12-23T09:00:00.000Z', 'shippedBy': 'Sara'};
      serve([row]);
      await sync.pull('st1');
      final o = (await store.byNumber('st1', 'ORD-9'))!;
      expect([o.shipping!.carrier, o.shipping!.trackingNumber, o.shipping!.shippedBy], ['TCS', 'T-9', 'Sara']);
      expect(o.shipping!.shippedAt, DateTime.utc(2026, 12, 23, 9));
      expect(OnlineOrder.fromJson(_row('x', 'ORD-1', 'new')).shipping, isNull);
      when(() => repo.onlineOrderStage('st1', 's', stage: 'cancelled', requestId: any(named: 'requestId'), collectMethod: any(named: 'collectMethod'), reason: any(named: 'reason'), approverToken: any(named: 'approverToken'), tracking: any(named: 'tracking')))
          .thenAnswer((_) async => _ok({..._row('s', 'ORD-9', 'cancelled', type: 'ship'), 'refund': {'mode': 'gateway', 'note': 'Paid online - refunded to the original payment.'}}));
      final r = await sync.changeStage(o, OnlineStage.cancelled, reason: 'x');
      expect(r.result, StageResult.sent);
      expect(r.message, contains('original payment'));
    });
  });
}
