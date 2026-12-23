import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/customer_display/customer_display.dart';

void main() {
  const cart = CustomerDisplayState(
    mode: DisplayMode.cart,
    lines: [DisplayLine(name: 'Tea', qty: '2 × 150', total: '300', note: '-10%')],
    subtotal: '300', total: '270', storeName: 'Jami store',
  );

  test('encode/decode keeps what the customer sees and nothing else', () {
    final back = CustomerDisplayState.decode(cart.encode())!;
    expect(back.mode, DisplayMode.cart);
    expect(back.lines.single.name, 'Tea');
    expect(back.total, '270');
    expect(cart.encode().contains('cost'), false);
    expect(CustomerDisplayState.decode('not json'), isNull);
    expect(CustomerDisplayState.decode('{"v":2}'), isNull);
    expect(CustomerDisplayState.decode('[1]'), isNull);
  });

  test('publisher → receiver: newest state wins, a late older one is ignored', () async {
    final t = InMemoryDisplayTransport();
    final rx = CustomerDisplayReceiver(t, '123456');
    final pub = CustomerDisplayPublisher(t, '123456');
    pub.show(cart);
    pub.show(CustomerDisplayState(mode: DisplayMode.payment, total: '270', paymentQr: 'raast://x', paymentLabel: 'Scan to pay'));
    await Future<void>.delayed(Duration.zero);
    expect(rx.state.mode, DisplayMode.payment);
    expect(rx.state.paymentQr, 'raast://x');
    // an old message arriving late
    await t.publish('123456', cart.copyWith(seq: 1).encode());
    await Future<void>.delayed(Duration.zero);
    expect(rx.state.mode, DisplayMode.payment);
    pub.thanks(storeName: 'Jami store');
    await Future<void>.delayed(Duration.zero);
    expect(rx.state.mode, DisplayMode.thanks);
    expect(rx.state.message, 'Thank you!');
    await rx.dispose();
  });

  test('other pair codes never see the message; a failing transport never throws into the sale', () async {
    final t = InMemoryDisplayTransport();
    final other = CustomerDisplayReceiver(t, '999999');
    CustomerDisplayPublisher(t, '123456').show(cart);
    await Future<void>.delayed(Duration.zero);
    expect(other.state.mode, DisplayMode.idle);
    await other.dispose();
    final broken = CustomerDisplayPublisher(_Broken(), '1');
    broken.show(cart);
    await Future<void>.delayed(Duration.zero);
    expect(broken.last.seq, 1);
  });

  test('pair code is six digits', () {
    expect(newPairCode((m) => 42), '000042');
    expect(newPairCode((m) => 999999), '999999');
  });
}

class _Broken implements DisplayTransport {
  @override
  Future<void> publish(String pairCode, String message) => Future.error('offline');
  @override
  Stream<String> subscribe(String pairCode) => const Stream.empty();
}
