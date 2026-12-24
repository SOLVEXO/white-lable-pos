// L4 (UI wiring) — customer display: pairing links, LAN WebSocket transport (loopback), relay polling, what the customer may see, the screens.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/customer_display/customer_display.dart';
import 'package:solvexo_pos/app/data/customer_display/customer_display_service.dart';
import 'package:solvexo_pos/app/data/customer_display/display_transports.dart';
import 'package:solvexo_pos/app/modules/customer_display/customer_display_settings_view.dart';
import 'package:solvexo_pos/app/modules/customer_display/customer_display_view.dart';
import 'package:solvexo_pos/core/design/design.dart';

import 'support/sale_harness.dart';

CustomerDisplayState cart(int seq, String total) => CustomerDisplayState(mode: DisplayMode.cart, lines: const [DisplayLine(name: 'Rice', qty: '2', total: '10.00')], total: total, seq: seq);

void main() {
  SaleHarness.setUpAllShared();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the pairing link round-trips; a bare 6-digit code means relay only; junk is refused', () {
    const p = DisplayPairing(code: '123456', host: '192.168.1.20', port: 41234);
    final back = DisplayPairing.parse(p.uri)!;
    expect((back.code, back.host, back.port), ('123456', '192.168.1.20', 41234));
    final relay = DisplayPairing.parse(' 654321 ')!;
    expect((relay.code, relay.host), ('654321', null));
    expect(DisplayPairing.parse('hello'), isNull);
    expect(DisplayPairing.parse('solvexo-display://1.2.3.4:5/12'), isNull);
  });

  test('LAN: a display with the right code gets the live state and the last one on connect; a wrong code never connects', () async {
    final host = LanDisplayHost(code: '111111');
    await host.start(address: InternetAddress.loopbackIPv4);
    addTearDown(host.stop);
    await host.publish('111111', cart(1, '10.00').encode()); // before anyone is connected
    final client = LanDisplayClient(host: '127.0.0.1', port: host.port!);
    final got = <String>[];
    final sub = client.subscribe('111111').listen(got.add);
    await Future.doWhile(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return got.isEmpty;
    }).timeout(const Duration(seconds: 5));
    expect(CustomerDisplayState.decode(got.first)!.total, '10.00'); // the replay
    await host.publish('111111', cart(2, '25.00').encode());
    await Future.doWhile(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return got.length < 2;
    }).timeout(const Duration(seconds: 5));
    expect(CustomerDisplayState.decode(got.last)!.total, '25.00');
    await sub.cancel();

    final bad = <String>[];
    final badSub = LanDisplayClient(host: '127.0.0.1', port: host.port!).subscribe('999999').listen(bad.add);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(bad, isEmpty);
    expect(host.connected, 0);
    await badSub.cancel();
  });

  test('relay: polls for newer states, and backs off (not spins) when the server cannot be reached', () async {
    var calls = 0;
    final seen = <int>[];
    final t = RelayDisplayTransport(
      put: (_, _) async => true,
      get: (pair, since) async {
        seen.add(since);
        calls++;
        if (calls == 1) return (ok: true, state: cart(3, '5.00').encode());
        if (calls == 2) return (ok: false, state: null);
        return (ok: true, state: null);
      },
      pause: const Duration(milliseconds: 10),
    );
    final got = <String>[];
    final sub = t.subscribe('123456').listen(got.add);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await sub.cancel();
    expect(got, hasLength(1));
    expect(seen.take(2), [0, 3]); // the second poll asks for anything after seq 3
  });

  test('the customer sees names, quantities, totals — nothing else (no cost, no employee)', () async {
    final h = SaleHarness();
    h.products = [product('a')];
    h.putController();
    h.c.addToCart(h.products.first);
    final s = displayStateOf(h.c, storeName: 'Corner Shop');
    expect(s.mode, DisplayMode.cart);
    expect(s.lines.single.name, h.products.first.name);
    expect(s.total, isNotNull);
    expect(s.encode(), isNot(contains('cost')));
    expect(displayStateOf((h..c.cartItems.clear()).c, storeName: 'Corner Shop').mode, DisplayMode.idle);
    Get.reset();
  });

  testWidgets('the customer screen shows the cart, the total, then thank-you, and ignores an older message', (t) async {
    final transport = InMemoryDisplayTransport();
    await t.pumpWidget(GetMaterialApp(theme: AppTheme.light, home: CustomerDisplayView(pairing: const DisplayPairing(code: '123456'), transport: transport, storeId: 's1')));
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('displayIdle')), findsOneWidget);
    transport.publish('123456', cart(2, '10.00').encode());
    await t.pump();
    await t.pump();
    expect(find.text('Rice'), findsOneWidget);
    expect(find.text('10.00'), findsWidgets);
    transport.publish('123456', cart(1, '99.00').encode()); // late, older
    await t.pump();
    expect(find.text('99.00'), findsNothing);
    transport.publish('123456', const CustomerDisplayState(mode: DisplayMode.thanks, seq: 3).encode());
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('displayThanks')), findsOneWidget);
  });

  testWidgets('the pairing screen validates what is typed, and Start opens the customer screen', (t) async {
    t.view.physicalSize = const Size(600, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(GetMaterialApp(theme: AppTheme.light, home: CustomerDisplaySettingsView(service: CustomerDisplayService(), transport: InMemoryDisplayTransport(), scan: () async => 'solvexo-display://relay/246810')));
    await t.pump();
    await t.enterText(find.byKey(const Key('displayInput')), 'nope');
    await t.tap(find.byKey(const Key('displayStart')));
    await t.pump();
    expect(find.textContaining('6-digit'), findsOneWidget);
    await t.tap(find.byKey(const Key('displayScan')));
    await t.pump();
    expect(find.text('solvexo-display://relay/246810'), findsOneWidget);
    await t.tap(find.byKey(const Key('displayStart')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('displayScreen')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    Get.reset();
  });
}
