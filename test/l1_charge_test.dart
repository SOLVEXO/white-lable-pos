// L1: Charge → receipt is a LOCAL write. Timing of 500 sales in a row, and the controller's behaviour: no network call anywhere on the Charge
// path, the sale is recorded + receipt out at once, online-only tenders fail fast, the status pill's states.
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/components/network_status_banner.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/online_gate.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/pos_home_controller.dart';
import 'package:solvexo_pos/app/network/base_client.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';
import 'package:solvexo_pos/utils/sound_util.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MockClient extends Mock implements BaseClient {}

PosProductModel _product() => PosProductModel(
      productId: 'a',
      name: 'Latte',
      type: 'physical',
      categoryId: 'c',
      variants: [PosProductVariant(variantId: 'a_v1', sku: 'SKU-a', price: 10, stock: 100000, isDefault: true)],
    );

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    Get.testMode = true;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('the write path: 500 sales in a row', () {
    late Directory tmp;
    late PendingSaleLocalStore store;
    late PosRepository repo;
    late PendingSaleSyncService sync;

    setUp(() async {
      Get.reset();
      tmp = await Directory.systemTemp.createTemp('l1_charge_');
      store = PendingSaleLocalStore(dbPath: '${tmp.path}/q.db', cipher: AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 5))));
      repo = PosRepository(client: _MockClient());
      // no repository calls are made by the engine in this test (we never let it send: no store id → it has nothing to sync for)
      sync = PendingSaleSyncService(posRepository: repo, localStore: store, currentStoreId: () async => 'nope', currentDeviceId: () async => 'DEVTIM', persistLastSync: false, hasCredentials: () => false);
      Get.put<PendingSaleSyncService>(sync);
    });
    tearDown(() async {
      Get.reset();
      await store.close();
      await tmp.delete(recursive: true);
    });

    test('payload → one transaction (sale + receipt + stock) → receipt, timed per sale', () async {
      final times = <int>[];
      for (var i = 0; i < 500; i++) {
        final w = Stopwatch()..start();
        final payload = repo.localFirstPayload(
          storeId: 'st1',
          sessionId: 'sess',
          registerId: 'r',
          employeeId: 'e',
          items: [
            {'productId': 'a', 'variantId': 'a_v1', 'qty': 2, 'unitPrice': 10.0}
          ],
          clientTotal: 20,
          clientCreatedAt: DateTime.now(),
          idempotencyKey: 'sale-$i',
          paymentMethod: 'cash',
          amountTendered: 20,
        );
        final res = await repo.recordSaleLocally(
          payload: payload,
          stockTaken: {'a_v1': 2},
          buildReceipt: (n) => ReceiptData.forOfflineSale(
            provisionalNumber: n,
            madeAt: DateTime.now(),
            currency: 'PKR',
            exponent: 2,
            items: const [(name: 'Latte', qty: 2, unitPrice: 10.0)],
            subtotal: 20,
            discount: 0,
            tax: 0,
            total: 20,
            payments: const [(method: 'cash', amount: 20.0, reference: null)],
            change: 0,
          ),
        );
        expect(res.created, isTrue);
        times.add(w.elapsedMicroseconds);
      }
      times.sort();
      double ms(int us) => us / 1000;
      final p50 = ms(times[250]), p95 = ms(times[475]), max = ms(times.last);
      // ignore: avoid_print
      print('L1 charge→receipt (write path, host machine, 500 sales): p50 ${p50.toStringAsFixed(2)} ms, p95 ${p95.toStringAsFixed(2)} ms, max ${max.toStringAsFixed(2)} ms');
      expect(p95, lessThan(300), reason: 'target: < 300 ms from Charge to receipt');
      expect(await store.countPending(), 500);
      expect(await store.pendingStockTaken('st1'), {'a_v1': 1000});
      final numbers = [for (var i = 0; i < 500; i++) (await store.getById('sale-$i'))!.provisionalNumber];
      expect(numbers.toSet().length, 500, reason: 'no duplicate receipt numbers');
      expect(numbers.last, 'OFF-DEVTIM-0500', reason: 'gap-free');
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('the controller', () {
    late _MockClient client;
    late PosRepository repo;
    late PosHomeController c;
    late PendingSaleLocalStore store;
    late PendingSaleSyncService sync;
    Directory? tmp;

    Future<void> pumpApp(WidgetTester t) => t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(home: const Scaffold(body: SizedBox.shrink()))));
    Future<void> settle(WidgetTester t) async {
      await t.pump();
      for (var i = 0; i < 3; i++) {
        await t.pump(const Duration(seconds: 4));
      }
    }

    Future<void> build(WidgetTester t) async {
      SoundUtil.enabled = false;
      SharedPreferences.setMockInitialValues({'pos_sound_effects': false});
      Get.reset();
      client = _MockClient();
      repo = PosRepository(client: client);
      tmp = (await t.runAsync(() => Directory.systemTemp.createTemp('l1_ctl_')))!;
      store = PendingSaleLocalStore(dbPath: '${tmp!.path}/q.db', cipher: AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 9))));
      sync = PendingSaleSyncService(posRepository: repo, localStore: store, currentStoreId: () async => 'store-1', currentDeviceId: () async => 'dev-AAAAAA', persistLastSync: false, hasCredentials: () => false);
      Get.put<PendingSaleSyncService>(sync);
      c = PosHomeController(posRepository: repo);
      c.storeId.value = 'store-1';
      c.sessionId.value = 'session-1';
      c.registerId.value = 'r';
      c.employeeId.value = 'e';
      c.selectedPayment.value = PosPaymentMethod.cash;
      final p = _product();
      c.cartItems.add(CartItem(product: p, variant: p.defaultVariant));
    }

    tearDown(() async {
      OnlineGate.reachabilityOverride = null;
      for (final t in [c.searchController, c.noteController, c.customerController, c.discountController, c.tenderedController, c.paymentReferenceController]) {
        t.dispose();
      }
      c.productScrollController.dispose();
      Get.reset();
    });

    testWidgets('Charge records the sale + receipt on the device, makes NO network call, and looks like any completed sale', (t) async {
      await build(t);
      await pumpApp(t);
      c.tenderedController.text = '20';
      await t.runAsync(() => c.completeSale());
      await settle(t);
      verifyZeroInteractions(client); // nothing on the Charge path touched the network (the test environment would also have refused it)
      expect(c.lastOutcome.value, SaleOutcome.recorded);
      expect(c.lastReceipt.value, isNotNull);
      expect(c.lastReceipt.value!.receiptNumber, matches(RegExp(r'^[A-Z0-9]{1,6}-\d{6}$')), reason: 'a register number (R1-000123), never OFF-');
      expect(c.hasItems, isFalse, reason: 'cart cleared at once');
      expect(c.lastChargeMs, isNotNull);
      expect(c.lastChargeMs!, lessThan(300));
      final rows = (await t.runAsync(() => store.getAll()))!;
      expect(rows.length, 1);
      expect(rows.single.payload['offline'], true);
      expect(rows.single.payload['localFirst'], true);
      expect(rows.single.payload['items'][0]['unitPrice'], 10.0);
      expect(rows.single.payload['clientTotal'], 10.0);
      expect(rows.single.payload['idempotencyKey'], isNotEmpty);
      expect(rows.single.payload['sessionId'], 'session-1');
      expect((await t.runAsync(() => store.pendingStockTaken('store-1'))), {'a_v1': 1});
    });

    testWidgets('a Raast QR sale with the server unreachable says so at once and records nothing (never a hang)', (t) async {
      await build(t);
      await pumpApp(t);
      final down = ReachabilityService(probe: (_) async => false);
      await down.check();
      await down.check();
      OnlineGate.reachabilityOverride = down;
      c.selectedPayment.value = PosPaymentMethod.raastQr;
      final w = Stopwatch()..start();
      await t.runAsync(() => c.completeSale());
      await settle(t);
      expect(w.elapsedMilliseconds, lessThan(2000));
      expect(c.lastOutcome.value, isNull);
      expect(await t.runAsync(() => store.countPending()), 0);
      expect(c.hasItems, isTrue, reason: 'the cart is kept — the cashier picks another way to pay');
      verifyZeroInteractions(client);
    });

    testWidgets('a coupon check with the server unreachable answers within the limit with a plain message', (t) async {
      await build(t);
      await pumpApp(t);
      final down = ReachabilityService(probe: (_) async => false);
      await down.check();
      await down.check();
      OnlineGate.reachabilityOverride = down;
      final msg = await c.applyCoupon('SAVE10');
      expect(msg, contains('needs an internet connection'));
      verifyZeroInteractions(client);
    });
  });

  group('status pill', () {
    ({String text, SyncTone tone, bool visible}) s({bool net = true, bool server = true, int pending = 0, int failed = 0, bool syncing = false, bool just = false}) =>
        syncChipState(interfaceOnline: net, serverReachable: server, pending: pending, failed: failed, syncing: syncing, justSynced: just);

    test('quiet when there is nothing to say; "All synced" only right after the queue emptied', () {
      expect(s().visible, isFalse);
      expect(s(just: true).text, 'All synced');
    });
    test('"12 waiting" / "Syncing 12…"', () {
      expect(s(pending: 12).text, '12 waiting');
      expect(s(pending: 12, syncing: true).text, 'Syncing 12…');
    });
    test('"Offline – selling locally" whether Wi-Fi is down OR the server is slow/down; the waiting count rides along', () {
      expect(s(net: false).text, 'Offline – selling locally');
      expect(s(server: false, pending: 3).text, 'Offline – selling locally · 3 waiting');
      expect(s(server: false).tone, SyncTone.local);
    });
    test('only a server refusal turns it to attention', () {
      expect(s(failed: 2, pending: 1).tone, SyncTone.attention);
      expect(s(failed: 1).text, contains('1 sale rejected'));
    });
  });
}
