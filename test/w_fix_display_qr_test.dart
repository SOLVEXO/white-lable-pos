// FIX-3: the Raast payment QR is mirrored on the customer display (with the amount and "Scan to pay") while it can be paid, and cleared at once
// when it is paid, cancelled, expired or the screen goes away.
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/customer_display/customer_display.dart';
import 'package:solvexo_pos/app/data/local/pending_qr_store.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_payment_intent_model.dart';
import 'package:solvexo_pos/app/modules/pos_home/qr/raast_qr_controller.dart';

import 'support/fake_payments.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakePaymentsRepo repo;
  late PendingQrStore store;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repo = FakePaymentsRepo();
    store = memoryQrStore();
    PaymentQrBroadcast.clear();
  });
  tearDown(() {
    Get.reset();
    PaymentQrBroadcast.clear();
  });

  RaastQrController make() => RaastQrController(
    amountMinor: 150000, sessionId: 's-1', saleAttemptKey: 'k', storeId: 'store-1', repository: repo, store: store,
    pollInterval: const Duration(milliseconds: 15), tick: const Duration(milliseconds: 15), clock: () => serverNow, keepAwake: (on) async {}, nonce: () => 'n',
  );

  test('the open QR is on the display with its amount; paid clears it', () async {
    repo.getScript.add(FakePaymentsRepo.ok(fakeIntent('pi-1', status: PosQrStatus.pending)));
    repo.getScript.add(FakePaymentsRepo.ok(fakeIntent('pi-1', status: PosQrStatus.confirmed)));
    final c = Get.put(make(), tag: 'a');
    expect(await until(() => PaymentQrBroadcast.current.value != null), isTrue);
    expect(PaymentQrBroadcast.current.value!.payload, contains('pi-1'));
    expect(PaymentQrBroadcast.current.value!.amount, isNotEmpty);
    expect((await c.result).isConfirmed, isTrue);
    expect(PaymentQrBroadcast.current.value, isNull);
  });

  test('cancelled clears it', () async {
    final c = Get.put(make(), tag: 'b');
    expect(await until(() => PaymentQrBroadcast.current.value != null), isTrue);
    await c.cancel();
    expect(PaymentQrBroadcast.current.value, isNull);
  });

  test('the till locking (detach) or the screen closing clears it', () async {
    final c = Get.put(make(), tag: 'c');
    expect(await until(() => PaymentQrBroadcast.current.value != null), isTrue);
    c.detach();
    expect(PaymentQrBroadcast.current.value, isNull);
    PaymentQrBroadcast.show(payload: 'x', amount: '1');
    c.onClose();
    expect(PaymentQrBroadcast.current.value, isNull);
  });

  test('the display state carries the QR, the label and the payment mode', () {
    const base = CustomerDisplayState(mode: DisplayMode.cart, total: 'Rs 1,500');
    final s = base.withPayment(qr: 'raast://pay/1', label: 'Scan to pay Rs 1,500');
    expect((s.mode, s.paymentQr, s.paymentLabel, s.total), (DisplayMode.payment, 'raast://pay/1', 'Scan to pay Rs 1,500', 'Rs 1,500'));
    expect(CustomerDisplayState.decode(s.encode())!.paymentQr, 'raast://pay/1');
  });
}
