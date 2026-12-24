// L3.1: the Orders tab. "Sales | Online orders (n)" appears only when the server advertises onlineOrders; "Start an exchange" and the offline
// return / exchange only when it advertises exchanges. An old production server shows the plain Transactions screen.
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/local/online_order_local_store.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/app/data/local/sealed_text.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/modules/pos_online_orders/views/orders_host.dart';
import 'package:solvexo_pos/app/modules/pos_orders/controllers/pos_orders_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MockRepo extends Mock implements PosRepository {}

/// The sales list is not what is tested here: it never starts loading (and so never reaches the network).
class _QuietOrders extends PosOrdersController {
  _QuietOrders(PosRepository r) : super(posRepository: r);
  @override
  void onInit() {} // ignore: must_call_super
}

void main() {
  late Directory tmp;
  late OnlineOrderLocalStore store;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    Get.reset();
    PosOrdersHost.segment.value = 0;
    tmp = await Directory.systemTemp.createTemp('l31_host_');
    store = OnlineOrderLocalStore(dbPath: '${tmp.path}/o.db', sealed: SealedText(cipher: AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 5)))));
    final repo = _MockRepo();
    Get.put<PosOrdersController>(_QuietOrders(repo));
    Get.put<OnlineOrderSyncService>(OnlineOrderSyncService(repository: repo, store: store, storeId: () async => 'st1'));
  });

  tearDown(() async {
    Get.reset();
    await store.close();
    await tmp.delete(recursive: true);
    ServerCapabilities.releaseTwo.value = null;
    ServerCapabilities.features.clear();
  });

  Future<void> pump(WidgetTester t) async {
    await t.pumpWidget(GetMaterialApp(home: Scaffold(body: PosOrdersHost())));
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('old production (no onlineOrders, no exchanges): plain Transactions, no switch, no exchange buttons', (t) async {
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features.assignAll({'salesBatch', 'pricingSync'});
    await pump(t);
    expect(find.byKey(const Key('ordersSegment')), findsNothing);
    expect(find.byKey(const Key('startExchange')), findsNothing);
    expect(find.byKey(const Key('startOfflineReturn')), findsNothing);
    expect(find.byKey(const Key('startOfflineExchange')), findsNothing);
    expect(find.text('Transactions'), findsWidgets);
  });

  testWidgets('capabilities not known yet: nothing new is shown', (t) async {
    await pump(t);
    expect(find.byKey(const Key('ordersSegment')), findsNothing);
    expect(find.byKey(const Key('startExchange')), findsNothing);
  });

  testWidgets('a server with onlineOrders + exchanges: the switch and the exchange entries appear; the switch opens the online list', (t) async {
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features.assignAll({'onlineOrders', 'exchanges'});
    await pump(t);
    expect(find.byKey(const Key('ordersSegment')), findsOneWidget);
    expect(find.text('Sales'), findsOneWidget);
    expect(find.text('Online orders'), findsOneWidget);
    expect(find.byKey(const Key('returnExchangeButton')), findsOneWidget);
    await t.tap(find.byKey(const Key('returnExchangeButton')));
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('startExchange')), findsOneWidget);
    expect(find.byKey(const Key('startOfflineReturn')), findsOneWidget);
    await t.tapAt(const Offset(5, 5));
    await t.pump(const Duration(milliseconds: 500));

    await t.tap(find.text('Online orders'));
    await t.pump(const Duration(milliseconds: 500));
    expect(PosOrdersHost.segment.value, 1);
    expect(find.byKey(const Key('onlineSearch')), findsOneWidget);
  });

  testWidgets('the switch label carries the number of new online orders', (t) async {
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features.assignAll({'onlineOrders'});
    Get.find<OnlineOrderSyncService>().newCount.value = 3;
    await pump(t);
    expect(find.text('Online orders (3)'), findsOneWidget);
    expect(find.byKey(const Key('startExchange')), findsNothing); // exchanges not advertised here
  });
}
