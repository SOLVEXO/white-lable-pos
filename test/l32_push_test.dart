import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/services/push_service.dart';

class _Gw implements PushGateway {
  bool grant = true;
  String? tok = 'tok-1';
  final refresh = StreamController<String>.broadcast();
  final fg = StreamController<Map<String, dynamic>>.broadcast();
  final opened = StreamController<Map<String, dynamic>>.broadcast();
  Map<String, dynamic>? initial;
  int deleted = 0;
  @override
  Future<bool> requestPermission() async => grant;
  @override
  Future<String?> getToken() async => tok;
  @override
  Stream<String> get onTokenRefresh => refresh.stream;
  @override
  Stream<Map<String, dynamic>> get onForeground => fg.stream;
  @override
  Stream<Map<String, dynamic>> get onOpened => opened.stream;
  @override
  Future<Map<String, dynamic>?> initialMessage() async => initial;
  @override
  Future<void> deleteToken() async => deleted++;
}

const _order = {
  'type': 'pos_online_order',
  'storeId': 's1',
  'orderId': 'o1',
  'orderNumber': '1234',
};

void main() {
  late _Gw gw;
  late List<String?> sent;
  late int syncs;
  late List<TillPush> opened;
  var eligible = true;

  PushService make() => PushService(
    gateway: gw,
    register: (t) async {
      sent.add(t);
      return true;
    },
    syncOrders: () async => syncs++,
    eligible: () => eligible,
    onOpenOrder: (p) async => opened.add(p),
  );

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    gw = _Gw();
    sent = [];
    syncs = 0;
    opened = [];
    eligible = true;
  });

  test(
    'registers the token once permission is granted; refreshes re-register',
    () async {
      final s = make();
      await s.start();
      expect(sent, ['tok-1']);
      gw.refresh.add('tok-2');
      await Future<void>.delayed(Duration.zero);
      expect(sent, ['tok-1', 'tok-2']);
      expect(s.token, 'tok-2');
    },
  );

  test('permission denied → nothing registered', () async {
    gw.grant = false;
    final s = make();
    await s.start();
    expect(sent, isEmpty);
    expect(s.enabled.value, isFalse);
  });

  test(
    'not a registered device, or an old server → does nothing at all',
    () async {
      eligible = false;
      await (make()).start();
      expect(sent, isEmpty);
      expect(
        PushService.supported,
        isFalse,
      ); // default rule: needs device mode AND the `tillPush` capability
    },
  );

  test(
    'foreground push only triggers the existing sync (badge / snackbar come from there); other types are ignored',
    () async {
      await make().start();
      gw.fg.add(_order);
      gw.fg.add({'type': 'something_else'});
      await Future<void>.delayed(Duration.zero);
      expect(syncs, 1);
      expect(opened, isEmpty);
    },
  );

  test(
    'tapping a push syncs, then opens that order; a cold start from a push does the same',
    () async {
      gw.initial = _order;
      await make().start();
      await Future<void>.delayed(Duration.zero);
      expect(opened.single.orderNumber, '1234');
      gw.opened.add({..._order, 'orderNumber': '77'});
      await Future<void>.delayed(Duration.zero);
      expect(opened.map((p) => p.orderNumber), ['1234', '77']);
      expect(syncs, 2);
    },
  );

  test(
    'stop removes the token on the server (sign-out) but not when the credentials are already revoked',
    () async {
      final s = make();
      await s.start();
      await s.stop();
      expect(sent, ['tok-1', null]);
      expect(gw.deleted, 1);
      expect(s.token, isNull);
      final r = make();
      await r.start();
      sent.clear();
      await r.stop(server: false);
      expect(sent, isEmpty);
    },
  );

  test('TillPush carries ids only', () {
    final p = TillPush.fromData(Map<String, dynamic>.from(_order))!;
    expect(p.isOnlineOrder, isTrue);
    expect(TillPush.fromData({}), isNull);
  });
}
