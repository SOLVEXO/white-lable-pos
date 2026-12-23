// L3.6: the Orders list totals count the same rows the shift report does (the shift with the exchange: the returned sale and the credit sale are
// ONE sale, credit is never cash), and Expected cash is live ("so far") while the shift is open.
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_report_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/modules/pos_orders/controllers/pos_orders_controller.dart';

class _Repo extends Mock implements PosRepository {}

PosSaleModel _sale(String n, {String status = 'completed', String method = 'cash', double refunded = 0}) => PosSaleModel.fromJson({
  '_id': n, 'saleNumber': 'POS-$n', 'storeId': 'store-1', 'sessionId': 's1', 'registerId': 'r', 'employeeId': 'e', 'status': status, 'subtotal': 500.0, 'total': 500.0,
  'paymentMethod': method, 'refundedAmount': refunded, 'customerName': 'Walk-in', 'createdAt': '2026-12-23T10:00:00.000Z', 'items': [],
});

void main() {
  setUp(() {
    Get.testMode = true;
    SharedPreferences.setMockInitialValues({'store_id': 'store-1'});
  });

  test('list totals: 18 cash sales + the exchange sale (credit) + the returned original (refunded) → the returned one is not counted twice, credit is not cash', () {
    final repo = _Repo();
    when(() => repo.getPosSettings(any())).thenAnswer((_) async => null);
    final c = PosOrdersController(posRepository: repo);
    c.sales.assignAll([
      for (var i = 0; i < 18; i++) _sale('$i'),
      _sale('orig', status: 'refunded', refunded: 500), // returned in the exchange
      _sale('new', method: 'exchange_credit'), // paid with the credit
      _sale('held', status: 'held'),
    ]);
    expect(c.txnCount, 19);
    expect(c.totalSales, 9500);
    expect(c.cashTotal, 9000);
    expect(c.avgTransaction, 500);
  });

  test('a partial refund is taken out of the sale and its cash', () {
    final repo = _Repo();
    when(() => repo.getPosSettings(any())).thenAnswer((_) async => null);
    final c = PosOrdersController(posRepository: repo);
    c.sales.assignAll([_sale('a', status: 'partially_refunded', refunded: 200)]);
    expect([c.txnCount, c.totalSales, c.cashTotal], [1, 300, 300]);
  });

  test('cash flow: an open shift says its Expected cash is live; a closed one (or an older server) does not', () {
    final open = PosSessionCashFlow.fromJson({'openingCash': 500, 'cashSales': 16500, 'cashIn': 0, 'cashOut': 0, 'expectedCash': 17000, 'expectedCashLive': true});
    expect([open.expectedCash, open.expectedIsLive], [17000, true]);
    final closed = PosSessionCashFlow.fromJson({'openingCash': 500, 'cashSales': 16500, 'cashIn': 0, 'cashOut': 0, 'expectedCash': 17000, 'closingCash': 17000, 'cashDifference': 0, 'expectedCashLive': false});
    expect(closed.expectedIsLive, isFalse);
    final old = PosSessionCashFlow.fromJson({'openingCash': 500, 'cashSales': 0, 'cashIn': 0, 'cashOut': 0, 'expectedCash': 0});
    expect(old.expectedIsLive, isFalse);
  });
}
