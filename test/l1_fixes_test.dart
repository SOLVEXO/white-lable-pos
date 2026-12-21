// L1.1: customer-bound price books priced on the till, "never block a sale on cached stock", register receipt numbers (no OFF- on normal receipts),
// the older-backend contract (every sale goes through the existing offline-replay path), and the price-age label.
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:mocktail/mocktail.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/local/catalog_local_store.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/app/data/models/pos/catalog_delta_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_catalog_admin_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_customer_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_settings_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/catalog_sync_service.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/price_freshness.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/pos_home_controller.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/sale_catalog.dart' show PriceAgeLabel;
import 'package:solvexo_pos/app/network/base_client.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';
import 'package:solvexo_pos/utils/sound_util.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MockClient extends Mock implements BaseClient {}

class _MockRepo extends Mock implements PosRepository {}

PosProductModel product({int stock = 100, String? barcode}) => PosProductModel(
      productId: 'a',
      name: 'Latte',
      type: 'physical',
      categoryId: 'c',
      variants: [PosProductVariant(variantId: 'a_v1', sku: 'SKU-a', barcode: barcode, price: 10, stock: stock, isDefault: true)],
    );

PriceBook book({int minor = 800, bool active = true}) => PriceBook(id: 'b1', name: 'Wholesale', active: active, entries: {'a_v1': minor}, inForce: active);

Response<dynamic> ok(Object? data, [int code = 201]) => Response(requestOptions: RequestOptions(path: ''), statusCode: code, data: data);

final dc = PendingSaleLocalStore.deviceCodeOf('dev-AAAAAA'); // the till under test is device dev-AAAAAA

void main() {
  late Directory tmp;
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    Get.testMode = true;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<void> pumpApp(WidgetTester t) => t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(home: const Scaffold(body: SizedBox.shrink()))));

  // ── a controller wired like the till, with the real queue ─────────────────────────────────────────────────────────────────────────
  late _MockClient client;
  late PosRepository repo;
  late PosHomeController c;
  late PendingSaleLocalStore store;
  late PendingSaleSyncService sync;

  Future<void> build(WidgetTester t, {PosProductModel? p, String registerName = 'Register 1'}) async {
    SoundUtil.enabled = false;
    SharedPreferences.setMockInitialValues({'pos_sound_effects': false, 'pos_register_name': registerName});
    Get.reset();
    client = _MockClient();
    repo = PosRepository(client: client);
    tmp = (await t.runAsync(() => Directory.systemTemp.createTemp('l11_')))!;
    store = PendingSaleLocalStore(dbPath: '${tmp.path}/q.db', cipher: AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 7))));
    sync = PendingSaleSyncService(posRepository: repo, localStore: store, currentStoreId: () async => 'store-1', currentDeviceId: () async => 'dev-AAAAAA', persistLastSync: false, hasCredentials: () => true);
    Get.put<PendingSaleSyncService>(sync);
    c = PosHomeController(posRepository: repo);
    c.storeId.value = 'store-1';
    c.sessionId.value = 'session-1';
    c.registerId.value = 'reg-1';
    c.employeeId.value = 'e';
    c.selectedPayment.value = PosPaymentMethod.cash;
    c.settings.value = const PosSettingsModel(storeId: 'store-1', taxRate: 0);
    if (p != null) c.allProducts.assignAll([p]);
  }

  tearDown(() async {
    PosHomeController.localFirstCheckout = true;
    ServerCapabilities.releaseTwo.value = null;
    ServerCapabilities.features.clear();
    try {
      for (final x in [c.searchController, c.noteController, c.customerController, c.discountController, c.tenderedController, c.paymentReferenceController]) {
        x.dispose();
      }
      c.productScrollController.dispose();
    } catch (_) {}
    Get.reset();
  });

  // ══ 1. customer price books ═══════════════════════════════════════════════════════════════════════════════════════════════════════
  group('customer-bound price book, priced on the till', () {
    testWidgets('a customer with a book: lines drop to the book price; sold locally → synced → ZERO price difference; clearing the customer restores list', (t) async {
      await build(t);
      await pumpApp(t);
      final p = product();
      c.priceBooks.assignAll([book()]);
      c.cartItems.add(CartItem(product: p, variant: p.defaultVariant));
      expect(c.cartItems.single.unitPrice, 10);
      c.attachCustomer(const PosCustomer(id: 'cu1', kind: 'pos', name: 'Ali Traders', priceBookId: 'b1'), null);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(c.cartItems.single.unitPrice, 8.0, reason: 'the book price, exactly as the server applies the customer\'s book');
      expect(c.total, 8.0);
      // a line added AFTER the customer is attached is priced the same way
      final q = PosProductModel(productId: 'b', name: 'Mocha', type: 'physical', categoryId: 'c', variants: [PosProductVariant(variantId: 'b_v1', sku: 'S', price: 5, stock: 9, isDefault: true)]);
      c.addToCart(q);
      expect(c.cartItems.last.unitPrice, 5.0, reason: 'a variant the book does not list keeps its list price');
      c.cartItems.removeLast();

      c.tenderedController.text = '8';
      await t.runAsync(() => c.completeSale());
      final rows = (await t.runAsync(() => store.getAll()))!;
      expect(rows.length, 1);
      final payload = rows.single.payload;
      expect(payload['items'][0]['unitPrice'], 8.0);
      expect(payload['clientTotal'], 8.0);
      expect(payload['customerId'], 'cu1');
      expect(payload.containsKey('priceBookId'), isFalse, reason: 'nothing picked by hand: the server resolves the customer\'s own book — the same one');

      // sync: a server that agrees (no priceDifference in the answer) → no difference noted on the receipt record, queue empty
      ServerCapabilities.releaseTwo.value = false;
      when(() => client.post(any(), data: any(named: 'data'), queryParameters: any(named: 'queryParameters'), requiresAuth: any(named: 'requiresAuth'), headers: any(named: 'headers')))
          .thenAnswer((_) async => ok({'success': true, 'data': {'_id': 's-1', 'saleNumber': 'INV-000001', 'total': 8}}));
      await t.runAsync(() => sync.syncNow());
      expect(await t.runAsync(() => store.countPending()), 0);
      final rec = (await t.runAsync(() => store.receiptByKey(payload['idempotencyKey'] as String)))!;
      expect(rec.realNumber, 'INV-000001');
      expect(rec.priceDiffMinor, isNull, reason: 'zero difference: nothing recorded');
    });

    testWidgets('no customer book / an expired book / a customer detached: list price', (t) async {
      await build(t);
      await pumpApp(t);
      final p = product();
      c.priceBooks.assignAll([book(active: false)]);
      c.cartItems.add(CartItem(product: p, variant: p.defaultVariant));
      c.attachCustomer(const PosCustomer(id: 'cu1', kind: 'pos', name: 'Ali', priceBookId: 'b1'), null);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(c.cartItems.single.unitPrice, 10, reason: 'an inactive book is not applied (the server would not either)');
      c.priceBooks.assignAll([book()]);
      await t.runAsync(() => c.resolveCustomerBook('cu1', hintBookId: 'b1'));
      expect(c.cartItems.single.unitPrice, 8);
      c.customerController.text = 'someone else'; // the name no longer matches → customer detached
      c.onCustomerTextChanged('someone else');
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(c.cartItems.single.unitPrice, 10);
    });

    testWidgets('a book picked by hand wins over the customer\'s (the server\'s own rule)', (t) async {
      await build(t);
      await pumpApp(t);
      final p = product();
      c.priceBooks.assignAll([book(), PriceBook(id: 'b2', name: 'Staff', entries: const {'a_v1': 600})]);
      c.cartItems.add(CartItem(product: p, variant: p.defaultVariant));
      c.attachCustomer(const PosCustomer(id: 'cu1', kind: 'pos', name: 'Ali', priceBookId: 'b1'), null);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      c.setPriceBook(c.priceBooks.last);
      expect(c.cartItems.single.unitPrice, 6);
    });

    testWidgets('with no hint from the picker the assignment kept ON THIS DEVICE is used (sale screen offline)', (t) async {
      await build(t);
      await pumpApp(t);
      final catalog = CatalogLocalStore(dbPath: '${tmp.path}/c.db');
      final cs = CatalogSyncService(repository: PosRepository(client: client), store: catalog, currentStoreId: () async => 'store-1', every: Duration.zero);
      Get.put<CatalogSyncService>(cs);
      await t.runAsync(() => catalog.applyPricing(
          'store-1',
          PricingDeltaPage(serverTime: DateTime.now(), more: false, nextCursor: null, books: [
            {'id': 'b1', 'name': 'Wholesale', 'active': true, 'inForce': true, 'entries': [{'variantId': 'a_v1', 'priceMinor': 800}]}
          ], customers: const [(id: 'cu9', priceBookId: 'b1')])));
      final p = product();
      c.cartItems.add(CartItem(product: p, variant: p.defaultVariant));
      c.attachCustomer(const PosCustomer(id: 'cu9', kind: 'pos', name: 'Offline Ali'), null); // no priceBookId from the picker
      await t.runAsync(() => c.resolveCustomerBook('cu9'));
      expect(c.cartItems.single.unitPrice, 8.0);
      await t.pump(const Duration(milliseconds: 10));
    });
  });

  group('pricing delta sync (books + customer assignments)', () {
    test('a pass stores books and assignments; a later delta with a null book removes the assignment; an older backend makes no call', () async {
      final dir = await Directory.systemTemp.createTemp('l11_ps_');
      addTearDown(() => dir.delete(recursive: true));
      final catalog = CatalogLocalStore(dbPath: '${dir.path}/c.db');
      final repo = _MockRepo();
      when(() => repo.getCatalogDelta(any(), updatedSince: any(named: 'updatedSince'), cursor: any(named: 'cursor'), limit: any(named: 'limit')))
          .thenAnswer((_) async => CatalogDeltaPage(serverTime: DateTime.utc(2026, 12, 1), more: false, nextCursor: null, products: const [], variants: const [], deletedVariantIds: const [], deletedProductIds: const []));
      final pages = <PricingDeltaPage>[
        PricingDeltaPage(serverTime: DateTime.utc(2026, 12, 1, 10), more: true, nextCursor: 'x', books: [
          {'id': 'b1', 'name': 'Wholesale', 'active': true, 'inForce': true, 'entries': [{'variantId': 'v1', 'priceMinor': 800}]}
        ], customers: const [(id: 'c1', priceBookId: 'b1')]),
        PricingDeltaPage(serverTime: DateTime.utc(2026, 12, 1, 10), more: false, nextCursor: null, books: const [], customers: const [(id: 'c2', priceBookId: 'b1')]),
        PricingDeltaPage(serverTime: DateTime.utc(2026, 12, 1, 11), more: false, nextCursor: null, books: const [], customers: const [(id: 'c1', priceBookId: null)]),
      ];
      var i = 0;
      final sinces = <DateTime?>[];
      when(() => repo.getPricingDelta(any(), updatedSince: any(named: 'updatedSince'), cursor: any(named: 'cursor'), limit: any(named: 'limit'))).thenAnswer((inv) async {
        sinces.add(inv.namedArguments[#updatedSince] as DateTime?);
        return pages[i++];
      });
      final s = CatalogSyncService(repository: repo, store: catalog, currentStoreId: () async => 'st', every: Duration.zero);
      s.pricingFeedAvailableProbe = () => false;
      await s.sync();
      verifyNever(() => repo.getPricingDelta(any(), updatedSince: any(named: 'updatedSince'), cursor: any(named: 'cursor'), limit: any(named: 'limit')));
      s.pricingFeedAvailableProbe = () => true;
      await s.sync();
      expect((await s.loadBooks('st')).single.entries, {'v1': 800});
      expect(await s.customerBookId('st', 'c1'), 'b1');
      expect(await s.customerBookId('st', 'c2'), 'b1');
      expect(s.pricingRevision.value, 1);
      await s.sync();
      expect(await s.customerBookId('st', 'c1'), isNull);
      expect(await s.customerBookId('st', 'c2'), 'b1');
      expect(sinces, [null, null, DateTime.utc(2026, 12, 1, 10)], reason: 'the second pass asks only for what changed since the first pass\'s server time');
      await catalog.close();
    });
  });

  // ══ 2. never block a sale on cached stock ═════════════════════════════════════════════════════════════════════════════════════════
  group('stock shows 0', () {
    testWidgets('default: warns "Stock shows 0 here, sell anyway?" and adds on Yes, adds nothing on No — from the grid AND from the scanner', (t) async {
      final p = product(stock: 0, barcode: '8901');
      await build(t, p: p);
      await pumpApp(t);
      final asked = <String>[];
      var answer = true;
      c.confirmSellAnyway = (pr, v) async {
        asked.add(pr.name);
        return answer;
      };
      c.addToCart(p); // grid tap
      await c.lastStockPrompt;
      expect(asked, ['Latte']);
      expect(c.cartItems.length, 1);
      c.cartItems.clear();
      answer = false;
      c.addToCart(p);
      await c.lastStockPrompt;
      expect(c.cartItems, isEmpty, reason: 'Cancel adds nothing');
      answer = true;
      await t.runAsync(() => c.addProductByBarcode('8901')); // scanner
      await t.runAsync(() => c.lastStockPrompt);
      expect(asked.length, 3);
      expect(c.cartItems.length, 1);
      // already on the sale: a second tap does not ask again (the cashier already said yes)
      c.addToCart(p);
      await t.runAsync(() => c.lastStockPrompt);
      expect(asked.length, 3);
      expect(c.cartItems.single.quantity.value, 2);
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('a negative cached count asks too; a positive one never does', (t) async {
      final neg = product(stock: -3);
      await build(t, p: neg);
      await pumpApp(t);
      var asked = 0;
      c.confirmSellAnyway = (pr, v) async {
        asked++;
        return true;
      };
      c.addToCart(neg);
      await c.lastStockPrompt;
      expect(asked, 1);
      c.cartItems.clear();
      c.addToCart(product(stock: 5));
      await c.lastStockPrompt;
      expect(asked, 1);
      expect(c.cartItems.length, 1);
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('"Block sales when stock is 0" ON: refused on the grid and on the scanner, nothing is asked', (t) async {
      final p = product(stock: 0, barcode: '8901');
      await build(t, p: p);
      await pumpApp(t);
      c.settings.value = const PosSettingsModel(storeId: 'store-1', taxRate: 0, blockSalesAtZeroStock: true);
      var asked = 0;
      c.confirmSellAnyway = (pr, v) async {
        asked++;
        return true;
      };
      c.addToCart(p);
      await t.runAsync(() => c.addProductByBarcode('8901'));
      await t.pump();
      expect(asked, 0);
      expect(c.cartItems, isEmpty);
      // the unlimited-stock item is never "0"
      final u = PosProductModel(productId: 'u', name: 'Service', type: 'physical', categoryId: 'c', variants: [PosProductVariant(variantId: 'u1', sku: 'S', price: 3, stock: 0, unlimitedStock: true, isDefault: true)]);
      c.addToCart(u);
      expect(c.cartItems.length, 1);
      await t.pump(const Duration(seconds: 5));
    });

    test('the setting is read from the store\'s security prefs and survives the settings cache; default OFF', () {
      final on = PosSettingsModel.fromJson({'storeId': 's', 'taxRate': 0, 'securityPrefs': {'blockSalesAtZeroStock': true}});
      expect(on.blockSalesAtZeroStock, isTrue);
      expect(PosSettingsModel.fromJson(on.toCacheJson()).blockSalesAtZeroStock, isTrue);
      expect(PosSettingsModel.fromJson({'storeId': 's', 'taxRate': 0}).blockSalesAtZeroStock, isFalse);
    });

    testWidgets('an oversell the server found on sync shows in Needs attention in plain words (server flag oversold_on_sync)', (t) async {
      final sale = PosSaleModel.fromJson({
        '_id': 's1', 'saleNumber': 'INV-1', 'storeId': 'st1', 'sessionId': 'se', 'registerId': 'r', 'employeeId': 'e', 'items': [], 'discount': 0, 'tax': 0,
        'subtotal': 40.0, 'total': 40.0, 'paymentMethod': 'cash', 'customerName': 'Walk-in', 'notes': '', 'status': 'completed', 'createdAt': '2026-12-01T10:00:00.000Z',
        'needsReview': true,
        'flags': [
          {'type': 'oversold_on_sync', 'detail': {'requested': 4, 'sku': 'SKU-a', 'available': 2}},
        ],
      });
      expect(sale.flags.single.description, contains('Sold 4 of SKU-a but only 2 were in stock'));
      expect(sale.needsReview, isTrue);
    });
  });

  // ══ 3. receipt numbers ═══════════════════════════════════════════════════════════════════════════════════════════════════════════
  group('register receipt numbers', () {
    test('short register codes', () {
      expect(PendingSaleLocalStore.registerCodeOf('Register 1', 'x'), 'R1');
      expect(PendingSaleLocalStore.registerCodeOf('Main counter', 'x'), 'MC');
      expect(PendingSaleLocalStore.registerCodeOf('Till 12', 'x'), 'T12');
      expect(PendingSaleLocalStore.registerCodeOf('1', 'x'), 'R1');
      expect(PendingSaleLocalStore.registerCodeOf('R1', 'x'), 'R1');
      expect(PendingSaleLocalStore.registerCodeOf('Till', 'x'), 'TILL');
      expect(PendingSaleLocalStore.registerCodeOf('Front Desk Express Lane Two', 'x').length, lessThanOrEqualTo(6));
      expect(PendingSaleLocalStore.registerCodeOf(null, '65f0a1b2c3d4e5f6a7b8c9d0'), 'RD0');
      expect(PendingSaleLocalStore.registerCodeOf('', ''), 'R');
    });

    testWidgets('Charge prints R1-000001, R1-000002… (gap-free), no "OFF-" and no "OFFLINE" note; old OFF- numbers are untouched', (t) async {
      await build(t);
      await pumpApp(t);
      final p = product();
      final keys = <String>[];
      for (var n = 0; n < 3; n++) {
        c.cartItems.add(CartItem(product: p, variant: p.defaultVariant));
        c.tenderedController.text = '10';
        await t.runAsync(() => c.completeSale());
        expect(c.lastReceipt.value!.receiptNumber, 'R1$dc-${(n + 1).toString().padLeft(6, '0')}');
        expect(c.lastReceipt.value!.offlineNote, isNull);
        expect(c.lastReceipt.value!.toPlainText(), isNot(contains('OFF')));
        keys.add((await t.runAsync(() => store.getAll()))!.last.id);
      }
      // the legacy path keeps its format
      final legacy = (await t.runAsync(() => store.enqueue('legacy-1', {'storeId': 'store-1', 'sessionId': 's', 'items': [], 'clientTotal': 1.0, 'idempotencyKey': 'legacy-1'}, deviceShort: 'dev-AAAAAA')))!;
      expect(legacy, 'OFF-AAAAAA-0001');
    });

    testWidgets('the number is the same after a crash replay (same key); a different register has its own sequence', (t) async {
      await build(t);
      await pumpApp(t);
      ReceiptData rd(String n) => ReceiptData.forOfflineSale(
          provisionalNumber: n, madeAt: DateTime.now(), currency: 'PKR', exponent: 2, items: const [(name: 'x', qty: 1, unitPrice: 1.0)], subtotal: 1, discount: 0, tax: 0, total: 1,
          payments: const [(method: 'cash', amount: 1.0, reference: null)], change: 0, showOfflineNote: false);
      Map<String, dynamic> pl(String k) => {'storeId': 'store-1', 'sessionId': 's', 'items': [], 'clientTotal': 1.0, 'idempotencyKey': k};
      final a = (await t.runAsync(() => store.enqueueLocalSale('k1', pl('k1'), registerPrefix: 'R1', buildReceipt: rd)))!;
      final again = (await t.runAsync(() => store.enqueueLocalSale('k1', pl('k1'), registerPrefix: 'R1', buildReceipt: rd)))!;
      final other = (await t.runAsync(() => store.enqueueLocalSale('k2', pl('k2'), registerPrefix: 'MC', buildReceipt: rd)))!;
      expect([a.number, a.created], ['R1-000001', true]);
      expect([again.number, again.created], ['R1-000001', false]);
      expect(other.number, 'MC-000001');
    });

    test('device codes: 2 characters, stable, different for devices registered one after another (ObjectId counter), safe for any id', () {
      String c(String id) => PendingSaleLocalStore.deviceCodeOf(id);
      expect(c('65f0a1b2c3d4e5f6a7b8c9d0'), c('65f0a1b2c3d4e5f6a7b8c9d0'));
      final codes = {for (var i = 0; i < 1296; i++) c('65f0a1b2c3d4e5f6a7${(0xb8c9d0 + i).toRadixString(16).padLeft(6, '0')}')};
      expect(codes.length, 1296, reason: 'any 1296 consecutive registrations get 1296 different codes');
      expect(c('65f0a1b2c3d4e5f6a7b8c9d0'), matches(RegExp(r'^[0-9A-Z]{2}$')));
      expect(c(''), '00');
      expect(c('dev-AAAAAA'), matches(RegExp(r'^[0-9A-Z]{2}$')));
      expect(c('dev-AAAAAA'), isNot(c('dev-AAAAAB')));
    });

    test('two devices on the same register "R1", both offline, 50 sales each: every printed number is unique, each device is gap-free', () async {
      final dir = await Directory.systemTemp.createTemp('l11_two_');
      addTearDown(() => dir.delete(recursive: true));
      final numbers = <String>[];
      for (final dev in ['65f0a1b2c3d4e5f6a7b8c9d0', '65f0a1b2c3d4e5f6a7b8c9d1']) {
        final st = PendingSaleLocalStore(dbPath: '${dir.path}/$dev.db', cipher: AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 3))));
        final sv = PendingSaleSyncService(posRepository: PosRepository(client: _MockClient()), localStore: st, currentStoreId: () async => 'store-1', currentDeviceId: () async => dev, persistLastSync: false, hasCredentials: () => false);
        final mine = <String>[];
        for (var i = 0; i < 50; i++) {
          final r = await sv.enqueueLocalSale(
            {'storeId': 'store-1', 'sessionId': 's', 'items': [], 'clientTotal': 1.0, 'idempotencyKey': '$dev-$i'},
            registerPrefix: PendingSaleLocalStore.registerCodeOf('R1', 'reg-1'),
            buildReceipt: (n) => ReceiptData.forOfflineSale(
                provisionalNumber: n, madeAt: DateTime.now(), currency: 'PKR', exponent: 2, items: const [(name: 'x', qty: 1, unitPrice: 1.0)], subtotal: 1, discount: 0, tax: 0, total: 1,
                payments: const [(method: 'cash', amount: 1.0, reference: null)], change: 0, showOfflineNote: false),
          );
          mine.add(r.number);
        }
        expect(mine.first, endsWith('-000001'));
        expect(mine.last, endsWith('-000050'));
        numbers.addAll(mine);
        await Future<void>.delayed(const Duration(milliseconds: 300)); // let the engine's background kick finish before the file goes
      }
      expect(numbers.length, 100);
      expect(numbers.toSet().length, 100, reason: 'no number printed twice across the two tills');
      expect(numbers.every((n) => RegExp(r'^R1[0-9A-Z]{2}-\d{6}$').hasMatch(n)), isTrue);
      expect(numbers.every((n) => PosRepository.wireProvisional(n) != null), isTrue, reason: 'every one is valid for the production DTO regex');
    });

    test('the number travels to the server as OFF-<code>-<digits>, which an older backend validates; nothing invalid is ever sent', () {
      expect(PosRepository.wireProvisional('R1-000123'), 'OFF-R1-000123');
      expect(PosRepository.wireProvisional('OFF-AAAAAA-0001'), 'OFF-AAAAAA-0001');
      expect(PosRepository.wireProvisional(null), isNull);
      expect(PosRepository.wireProvisional('R1/000123'), isNull);
      final oldDtoRule = RegExp(r'^OFF-[A-Za-z0-9]{1,12}-\d{1,8}$');
      expect(oldDtoRule.hasMatch(PosRepository.wireProvisional('R1-000123')!), isTrue);
      expect(oldDtoRule.hasMatch(PosRepository.wireProvisional('T12-999999')!), isTrue);
    });

    test('display: OFF-R1-000123 shows as R1-000123; the old format is left as it is; the reprint line says which it is', () {
      expect(displayReceiptRef('OFF-R1-000123'), 'R1-000123');
      expect(displayReceiptRef('OFF-3FA9C1-0007'), 'OFF-3FA9C1-0007');
      expect(receiptRefLine('R1-000123'), 'Original no. R1-000123');
      expect(receiptRefLine('OFF-R1-000123'), 'Original no. R1-000123');
      expect(receiptRefLine('OFF-3FA9C1-0007'), 'Offline ref OFF-3FA9C1-0007');
    });

    testWidgets('after sync the reprint shows the server INV- number and keeps the register number as a reference', (t) async {
      await build(t);
      await pumpApp(t);
      final p = product();
      c.cartItems.add(CartItem(product: p, variant: p.defaultVariant));
      c.tenderedController.text = '10';
      await t.runAsync(() => c.completeSale());
      final key = (await t.runAsync(() => store.getAll()))!.single.id;
      ServerCapabilities.releaseTwo.value = false;
      when(() => client.post(any(), data: any(named: 'data'), queryParameters: any(named: 'queryParameters'), requiresAuth: any(named: 'requiresAuth'), headers: any(named: 'headers')))
          .thenAnswer((_) async => ok({'success': true, 'data': {'_id': 's-1', 'saleNumber': 'INV-000007', 'total': 10}}));
      await t.runAsync(() => sync.syncNow());
      final rec = (await t.runAsync(() => store.receiptByKey(key)))!;
      expect(rec.receipt!.receiptNumber, 'INV-000007');
      expect(rec.receipt!.offlineRef, 'R1$dc-000001');
      expect(rec.receipt!.toPlainText(), contains('Original no. R1$dc-000001'));
    });

    testWidgets('searching by the new number falls back to the OFF- form; INV- and CN- are asked once', (t) async {
      await build(t);
      await pumpApp(t);
      final asked = <String>[];
      when(() => client.get(any(), queryParameters: any(named: 'queryParameters'), requiresAuth: any(named: 'requiresAuth'), headers: any(named: 'headers'))).thenAnswer((inv) async {
        final path = inv.positionalArguments.first as String;
        asked.add(path);
        return ok({'success': true, 'data': path.contains('OFF-R1-000123') ? [_saleJson()] : <dynamic>[]}, 200);
      });
      final found = (await t.runAsync(() => repo.lookupSales('store-1', 'R1-000123')))!;
      expect(found.length, 1);
      expect(asked.length, 2);
      asked.clear();
      expect((await t.runAsync(() => repo.lookupSales('store-1', 'INV-000123')))!, isEmpty);
      expect(asked.length, 1);
    });
  });

  // ══ 4. the older backend ═══════════════════════════════════════════════════════════════════════════════════════════════════════════
  group('older backend (production today): no /sales/batch, no price rules', () {
    for (final caps in ['unknown (probe not answered)', 'release two but no L1 features', 'older server']) {
      testWidgets('capabilities $caps → each sale is one POST /pos/sales in the offline-replay shape, never /sales/batch; accepted → queue empty', (t) async {
        await build(t);
        await pumpApp(t);
        switch (caps) {
          case 'unknown (probe not answered)':
            ServerCapabilities.releaseTwo.value = null;
          case 'release two but no L1 features':
            ServerCapabilities.releaseTwo.value = true;
            ServerCapabilities.features.assignAll({'barcodeGenerate'});
          default:
            ServerCapabilities.releaseTwo.value = false;
        }
        final p = product();
        final posts = <({String path, Map<String, dynamic> data, Map<String, dynamic>? headers})>[];
        // the OLD server's rules, as code: only a replay that says `offline: true` is accepted when the prices/total are not the server's; a live sale
        // with a mismatching total is refused ("does not match"). The provisional number must match its DTO regex.
        when(() => client.post(any(), data: any(named: 'data'), queryParameters: any(named: 'queryParameters'), requiresAuth: any(named: 'requiresAuth'), headers: any(named: 'headers'))).thenAnswer((inv) async {
          final path = inv.positionalArguments.first as String;
          final data = (inv.namedArguments[#data] as Map).cast<String, dynamic>();
          posts.add((path: path, data: data, headers: (inv.namedArguments[#headers] as Map?)?.cast<String, dynamic>()));
          if (path.contains('/sales/batch')) {
            throw DioException(requestOptions: RequestOptions(path: path), response: Response(requestOptions: RequestOptions(path: path), statusCode: 404, data: {'message': 'Cannot POST'}), type: DioExceptionType.badResponse);
          }
          if (data['offline'] != true) return ok({'success': false, 'message': 'clientTotal does not match'}, 400);
          final pn = data['provisionalNumber'] as String?;
          if (pn != null && !RegExp(r'^OFF-[A-Za-z0-9]{1,12}-\d{1,8}$').hasMatch(pn)) return ok({'message': 'provisionalNumber must look like OFF-<device>-<number>'}, 400);
          return ok({'success': true, 'data': {'_id': 's-${posts.length}', 'saleNumber': 'INV-00000${posts.length}', 'total': 99}});
        });
        for (var n = 0; n < 3; n++) {
          c.cartItems.add(CartItem(product: p, variant: p.defaultVariant));
          c.tenderedController.text = '10';
          await t.runAsync(() => c.completeSale());
        }
        await t.runAsync(() => sync.syncNow());
        expect(await t.runAsync(() => store.countPending()), 0, reason: 'every sale accepted by the old rules');
        expect(await t.runAsync(() => store.countFailed()), 0);
        final sales = posts.where((x) => !x.path.contains('/batch')).toList();
        expect(sales.length, 3);
        for (final s in sales) {
          expect(s.path, endsWith('/pos/sales'));
          expect(s.data['offline'], true, reason: 'the replay path the old server judges leniently');
          expect(DateTime.tryParse('${s.data['clientCreatedAt']}'), isNotNull);
          for (final line in (s.data['items'] as List).cast<Map>()) {
            expect(line['unitPrice'], isNotNull, reason: 'the price the till charged — recorded by the old server as sold');
            expect(line['variantId'], isNotNull);
          }
          expect(s.data['provisionalNumber'], matches(RegExp('^OFF-R1$dc-00000[1-3]\$')));
          expect(s.headers!['Idempotency-Key'], isNotNull);
        }
        expect(posts.where((x) => x.path.contains('/batch')).length, lessThanOrEqualTo(caps == 'release two but no L1 features' || caps == 'older server' ? 0 : 0), reason: 'the batch route is never tried without the salesBatch capability');
      });
    }

    testWidgets('a customer-book sale against the old server is still accepted (priced at the book price, recorded as sold)', (t) async {
      await build(t);
      await pumpApp(t);
      ServerCapabilities.releaseTwo.value = false;
      final p = product();
      c.priceBooks.assignAll([book()]);
      c.cartItems.add(CartItem(product: p, variant: p.defaultVariant));
      c.attachCustomer(const PosCustomer(id: 'cu1', kind: 'pos', name: 'Ali', priceBookId: 'b1'), null);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      c.tenderedController.text = '8';
      await t.runAsync(() => c.completeSale());
      Map<String, dynamic>? sent;
      when(() => client.post(any(), data: any(named: 'data'), queryParameters: any(named: 'queryParameters'), requiresAuth: any(named: 'requiresAuth'), headers: any(named: 'headers'))).thenAnswer((inv) async {
        sent = (inv.namedArguments[#data] as Map).cast<String, dynamic>();
        return ok({'success': true, 'data': {'_id': 's1', 'saleNumber': 'INV-000001', 'total': 8}});
      });
      await t.runAsync(() => sync.syncNow());
      expect(sent!['items'][0]['unitPrice'], 8.0);
      expect(sent!['offline'], true);
      expect(await t.runAsync(() => store.countPending()), 0);
    });
  });

  // ══ 5. price age ═══════════════════════════════════════════════════════════════════════════════════════════════════════════════
  group('"Prices updated … ago"', () {
    test('wording', () {
      expect(PriceFreshness.ageText(const Duration(seconds: 10)), 'Prices updated just now');
      expect(PriceFreshness.ageText(const Duration(minutes: 3)), 'Prices updated 3 min ago');
      expect(PriceFreshness.ageText(const Duration(hours: 5, minutes: 10)), 'Prices updated 5 h ago');
      expect(PriceFreshness.ageText(const Duration(days: 3)), 'Prices updated 3 d ago');
      expect(PriceFreshness.isStale(const Duration(hours: 23), 24), isFalse);
      expect(PriceFreshness.isStale(const Duration(hours: 24), 24), isTrue);
      expect(PriceFreshness.hoursLabel(24), '1 day');
      expect(PriceFreshness.hoursLabel(12), '12 hours');
    });

    testWidgets('quiet grey line; amber after the configured age (default 24 h); changing the setting moves the line', (t) async {
      await build(t);
      PriceFreshness.staleHours.value = 24;
      final now = DateTime(2026, 12, 21, 12);
      await t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(home: Scaffold(body: PriceAgeLabel(c: c, clock: () => now)))));
      expect(find.byType(Text), findsNothing, reason: 'nothing known yet');
      c.catalogUpdatedAt.value = now.subtract(const Duration(minutes: 3));
      await t.pump();
      expect(find.text('Prices updated 3 min ago'), findsOneWidget);
      expect(find.byKey(const Key('priceAge')), findsOneWidget);
      c.catalogUpdatedAt.value = now.subtract(const Duration(hours: 30));
      await t.pump();
      expect(find.byKey(const Key('priceAgeStale')), findsOneWidget);
      expect(find.text('Prices updated 30 h ago'), findsOneWidget);
      PriceFreshness.staleHours.value = 48;
      await t.pump();
      expect(find.byKey(const Key('priceAge')), findsOneWidget);
      PriceFreshness.staleHours.value = 24;
    });
  });
}

Map<String, dynamic> _saleJson() => {
      '_id': 's1', 'saleNumber': 'INV-000009', 'storeId': 'store-1', 'sessionId': 'se', 'registerId': 'r', 'employeeId': 'e', 'items': [], 'discount': 0, 'tax': 0,
      'subtotal': 10.0, 'total': 10.0, 'paymentMethod': 'cash', 'customerName': 'Walk-in', 'notes': '', 'status': 'completed', 'createdAt': '2026-12-01T10:00:00.000Z',
    };
