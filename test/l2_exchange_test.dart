// L2 on the till: the exchange flow — items back (the Return flow's own maths), new items (priced by the server quote), the difference,
// ONE request, manager approval, the "finish it" retry, and the screens.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/components/reason_picker_sheet.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/modules/pos_exchange/controllers/pos_exchange_controller.dart';
import 'package:solvexo_pos/app/modules/pos_exchange/views/pos_exchange_view.dart';
import 'package:solvexo_pos/core/design/design.dart';

import 'g25_returns_documents_test.dart' show invoiceSale;
import 'support/sale_harness.dart';

const _coffee = PosProductVariant(variantId: 'v9', sku: 'COF', price: 20.0, stock: 5, isDefault: true);
const _coffeeProduct = PosProductModel(productId: 'p9', name: 'Coffee', type: 'physical', categoryId: 'c', variants: [_coffee]);
const _quote = PosQuote(subtotal: 20.0, discount: 0, tax: 2.0, total: 22.0, taxRate: 0.1, currency: 'USD', currencyExponent: 2, settingsVersion: 3);

Map<String, dynamic> _result({int returned = 990, int newTotal = 2200}) => {
      'exchangeId': 'new-1',
      'direction': newTotal - returned > 0 ? 'customer_pays' : 'store_refunds',
      'returnedMinor': returned,
      'newMinor': newTotal,
      'netMinor': newTotal - returned,
      'sale': {'_id': 'new-1', 'saleNumber': 'POS-00008', 'invoice': {'number': 'INV-000008'}},
      'returned': {'refundedAmount': returned / 100, 'creditNote': {'id': 'cn1', 'number': 'CN-000009', 'totalMinor': returned}},
    };

void main() {
  SaleHarness.setUpAllShared();
  setUp(() => SharedPreferences.setMockInitialValues({'store_id': 'store-1', 'pos_session_id': 'sess-1', 'pos_register_id': 'reg-1', 'pos_employee_id': 'emp-1'}));
  late MockPosRepository repo;
  setUp(() {
    Get.reset();
    repo = MockPosRepository();
    ReasonPicker.testOverride = (_) async => const PosReasonChoice('wrong_item', 'size');
    when(() => repo.lastErrorCode).thenReturn(null);
    when(() => repo.lastErrorReasons).thenReturn(const []);
    when(() => repo.getSaleById('sale-1')).thenAnswer((_) async => invoiceSale());
    when(() => repo.searchProducts(storeId: any(named: 'storeId'), q: any(named: 'q'))).thenAnswer((_) async => [_coffeeProduct]);
    when(() => repo.quoteSale(storeId: any(named: 'storeId'), items: any(named: 'items'), customerId: any(named: 'customerId'))).thenAnswer((_) async => (quote: _quote, message: null, code: null));
  });
  tearDown(() {
    Get.reset();
    ReasonPicker.testOverride = null;
  });

  void stubExchange(Future<({Map<String, dynamic>? data, String? message})> Function(Invocation) f) {
    when(() => repo.exchangeSale(any(),
        returnItems: any(named: 'returnItems'), saleBody: any(named: 'saleBody'), reasonCode: any(named: 'reasonCode'), reason: any(named: 'reason'),
        receiptPresented: any(named: 'receiptPresented'), approverToken: any(named: 'approverToken'), refundTo: any(named: 'refundTo'))).thenAnswer(f);
  }

  Future<PosExchangeController> ready({String? approval}) async {
    final c = PosExchangeController(repository: repo, saleId: 'sale-1', approval: ({required String reason, PosRepository? repository}) async => approval);
    Get.put(c);
    await c.load();
    c.setQty('i1', 1);
    await c.search('cof');
    c.addVariant(_coffeeProduct, _coffee);
    await c.requote();
    return c;
  }

  group('exchange flow (controller)', () {
    test('the difference: 1 Tea back (9.90) for a 22.00 coffee → the customer pays 12.10', () async {
      final c = await ready();
      expect([c.estimateMinor, c.newTotalMinor, c.netMinor, c.direction], [990, 2200, 1210, 'customer_pays']);
      expect(c.canConfirm, isTrue);
    });

    test('cheaper new item → the store gives back; equal → even', () async {
      final c = await ready();
      c.setQty('i1', 3); // 29.70 back
      expect([c.netMinor, c.direction], [-770, 'store_refunds']);
      c.setQty('i1', 1);
      when(() => repo.quoteSale(storeId: any(named: 'storeId'), items: any(named: 'items'), customerId: any(named: 'customerId')))
          .thenAnswer((_) async => (quote: const PosQuote(subtotal: 9, discount: 0, tax: 0.9, total: 9.9, taxRate: 0.1, currency: 'USD', currencyExponent: 2, settingsVersion: 3), message: null, code: null));
      await c.requote();
      expect(c.direction, 'even');
    });

    test('confirm sends ONE request: the returned lines + a sale body whose cash tendered = what the customer hands over + the returned value', () async {
      final c = await ready();
      stubExchange((_) async => (data: _result(), message: null));
      c.handed.value = 15.0; // 12.10 due, 15.00 handed
      expect(await c.confirmExchange(), isTrue);
      final v = verify(() => repo.exchangeSale('sale-1',
          returnItems: captureAny(named: 'returnItems'), saleBody: captureAny(named: 'saleBody'), reasonCode: 'wrong_item', reason: 'size',
          receiptPresented: any(named: 'receiptPresented'), approverToken: null, refundTo: any(named: 'refundTo')));
      v.called(1);
      final items = v.captured[0] as List;
      final body = v.captured[1] as Map<String, dynamic>;
      expect(items, [{'saleItemId': 'i1', 'qty': 1}]);
      expect(body['items'], [{'productId': 'p9', 'variantId': 'v9', 'qty': 1, 'unitPrice': 20.0}]);
      expect(body['clientTotal'], 22.0);
      expect(body['paymentMethod'], 'cash');
      expect(body['amountTendered'], closeTo(24.9, 0.001)); // 15.00 + 9.90: the server's change is then 2.90
      expect(body['sessionId'], 'sess-1');
      expect(c.exchange.value?['netMinor'], 1210);
    });

    test('a manager must approve → asks once, then resends with that manager\'s token', () async {
      final c = await ready(approval: 'mgr-token');
      var calls = 0;
      stubExchange((_) async {
        calls++;
        return calls == 1 ? (data: null, message: 'x') : (data: _result(), message: null);
      });
      when(() => repo.lastErrorCode).thenAnswer((_) => calls == 1 ? 'RETURN_NEEDS_MANAGER' : null);
      when(() => repo.lastErrorReasons).thenReturn(const ['no_original_receipt']);
      expect(await c.confirmExchange(), isTrue);
      verify(() => repo.exchangeSale('sale-1', returnItems: any(named: 'returnItems'), saleBody: any(named: 'saleBody'), reasonCode: any(named: 'reasonCode'), reason: any(named: 'reason'), receiptPresented: any(named: 'receiptPresented'), approverToken: 'mgr-token', refundTo: any(named: 'refundTo'))).called(1);
    });

    test('approval declined → nothing is sent twice, no result', () async {
      final c = await ready(approval: null);
      stubExchange((_) async => (data: null, message: 'x'));
      when(() => repo.lastErrorCode).thenReturn('RETURN_NEEDS_MANAGER');
      expect(await c.confirmExchange(), isFalse);
      expect(c.exchange.value, isNull);
      verify(() => repo.exchangeSale(any(), returnItems: any(named: 'returnItems'), saleBody: any(named: 'saleBody'), reasonCode: any(named: 'reasonCode'), reason: any(named: 'reason'), receiptPresented: any(named: 'receiptPresented'), approverToken: any(named: 'approverToken'), refundTo: any(named: 'refundTo'))).called(1);
    });

    test('EXCHANGE_INCOMPLETE tells the cashier to press Confirm again (nothing doubles)', () async {
      final c = await ready();
      stubExchange((_) async => (data: null, message: 'x'));
      when(() => repo.lastErrorCode).thenReturn('EXCHANGE_INCOMPLETE');
      expect(await c.confirmExchange(), isFalse);
      expect(c.error.value, contains('Confirm again'));
    });

    test('cannot confirm without items back, without new items, or without a price', () async {
      final c = PosExchangeController(repository: repo, saleId: 'sale-1');
      Get.put(c);
      await c.load();
      expect(c.canConfirm, isFalse);
      c.setQty('i1', 1);
      expect(c.canConfirm, isFalse); // no new items
      when(() => repo.quoteSale(storeId: any(named: 'storeId'), items: any(named: 'items'), customerId: any(named: 'customerId'))).thenAnswer((_) async => (quote: null, message: null, code: null));
      c.addVariant(_coffeeProduct, _coffee);
      await c.requote();
      expect(c.canConfirm, isFalse);
      expect(c.quoteProblem.value, isNotNull);
    });

    test('handing over less than the difference is refused before anything is sent', () async {
      final c = await ready();
      c.handed.value = 5.0;
      expect(await c.confirmExchange(), isFalse);
      expect(c.error.value, contains('less than the difference'));
      verifyNever(() => repo.exchangeSale(any(), returnItems: any(named: 'returnItems'), saleBody: any(named: 'saleBody'), reasonCode: any(named: 'reasonCode'), reason: any(named: 'reason'), receiptPresented: any(named: 'receiptPresented'), approverToken: any(named: 'approverToken'), refundTo: any(named: 'refundTo')));
    });
  });

  group('exchange screens', () {
    Future<void> pumpView(WidgetTester t, PosExchangeController c) async {
      await t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(theme: AppTheme.light, home: PosExchangeView(controller: c))));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
    }

    testWidgets('shows both sides and the headline "Customer pays 12.10", then the done screen with both documents', (t) async {
      late PosExchangeController c;
      await t.runAsync(() async {
        c = await ready();
      });
      stubExchange((_) async => (data: _result(), message: null));
      await t.binding.setSurfaceSize(const Size(800, 3000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await pumpView(t, c);
      expect(find.byKey(const Key('exchangeHeadline')), findsOneWidget);
      expect(find.text('Customer pays \$12.10'), findsOneWidget);
      expect(find.byKey(const Key('exchangeBackTotal')), findsOneWidget);
      expect(find.byKey(const Key('exchangeNewTotal')), findsOneWidget);
      await t.runAsync(() async {
        expect(await c.confirmExchange(), isTrue);
      });
      Get.to<void>(() => PosExchangeDoneView(c: c));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(find.text('Exchange recorded'), findsOneWidget);
      expect(find.textContaining('CN-000009'), findsOneWidget);
      expect(find.textContaining('INV-000008'), findsOneWidget);
      expect(find.text('Customer pays \$12.10'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
    });
  });
}
