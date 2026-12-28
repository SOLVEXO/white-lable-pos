import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/repositories/pos_device_repository.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';

/// One push the till received (or was opened from): `type` is `pos_online_order` for "New online order #1234". Never carries customer data.
class TillPush {
  const TillPush({
    required this.type,
    this.orderId,
    this.orderNumber,
    this.storeId,
  });
  final String type;
  final String? orderId;
  final String? orderNumber;
  final String? storeId;

  static TillPush? fromData(Map<String, dynamic> d) {
    final type = d['type']?.toString();
    if (type == null || type.isEmpty) return null;
    return TillPush(
      type: type,
      orderId: d['orderId']?.toString(),
      orderNumber: d['orderNumber']?.toString(),
      storeId: d['storeId']?.toString(),
    );
  }

  bool get isOnlineOrder => type == 'pos_online_order';
}

/// The slice of firebase_messaging the till uses — so tests never touch a platform channel.
abstract class PushGateway {
  /// Asks the OS for permission (Android 13+ / iOS). True when granted.
  Future<bool> requestPermission();
  Future<String?> getToken();
  Stream<String> get onTokenRefresh;
  Stream<Map<String, dynamic>> get onForeground;
  Stream<Map<String, dynamic>> get onOpened;
  Future<Map<String, dynamic>?> initialMessage();
  Future<void> deleteToken();
}

class FirebasePushGateway implements PushGateway {
  FirebaseMessaging get _m => FirebaseMessaging.instance;
  @override
  Future<bool> requestPermission() async {
    final s = await _m.requestPermission();
    return s.authorizationStatus == AuthorizationStatus.authorized ||
        s.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> getToken() => _m.getToken();
  @override
  Stream<String> get onTokenRefresh => _m.onTokenRefresh;
  @override
  Stream<Map<String, dynamic>> get onForeground =>
      FirebaseMessaging.onMessage.map((m) => m.data);
  @override
  Stream<Map<String, dynamic>> get onOpened =>
      FirebaseMessaging.onMessageOpenedApp.map((m) => m.data);
  @override
  Future<Map<String, dynamic>?> initialMessage() async =>
      (await _m.getInitialMessage())?.data;
  @override
  Future<void> deleteToken() => _m.deleteToken();
}

/// L3.2 — "New online order" pushes on this till.
///  * Registers this till's FCM token with the backend (per device; the backend keeps it per store and drops it on revoke / sign-out) — only on a
///    registered device (device mode) and only when the server advertises `tillPush`.
///  * A push while the app is open just triggers the existing online-order sync, so the badge and the in-app notice come from the same place as ever.
///  * Tapping a push (app in background or closed) calls [onOpenOrder] with the order, which the app wires to "Orders → Online orders → the order".
/// Nothing here can block selling: every call is best effort.
class PushService extends GetxService {
  PushService({
    PushGateway? gateway,
    Future<bool> Function(String? token)? register,
    Future<void> Function()? syncOrders,
    bool Function()? eligible,
    this.onOpenOrder,
  }) : _eligible = eligible ?? (() => supported),
       _gw = gateway ?? FirebasePushGateway(),
       _register = register ?? ((t) => PosDeviceRepository().setPushToken(t)),
       _syncOrders =
           syncOrders ?? (() async => OnlineOrderSyncService.maybe?.sync());

  final bool Function() _eligible;
  final PushGateway _gw;
  final Future<bool> Function(String? token) _register;
  final Future<void> Function() _syncOrders;

  /// Wired by the app shell: show this order in Online orders. Called with the push's order number / id.
  Future<void> Function(TillPush push)? onOpenOrder;

  final RxBool enabled = false.obs;

  /// Counts the test pushes that arrived while the app was open (Settings → Notifications → Send test notification).
  final RxInt testReceived = 0.obs;
  String? _token;
  final _subs = <StreamSubscription<dynamic>>[];
  bool _started = false;

  @visibleForTesting
  String? get token => _token;

  static PushService? get maybe =>
      Get.isRegistered<PushService>() ? Get.find<PushService>() : null;

  static bool get supported =>
      AppPreferences.cachedDeviceMode &&
      ServerCapabilities.advertises('tillPush');

  /// Call after the till is signed in / set up and again on each start. Safe to call repeatedly.
  Future<void> start() async {
    if (!_eligible()) return;
    try {
      if (!_started) {
        _started = true;
        _subs.add(_gw.onTokenRefresh.listen((t) => unawaited(_save(t))));
        _subs.add(_gw.onForeground.listen(_foreground));
        _subs.add(_gw.onOpened.listen((d) => unawaited(_opened(d))));
        final first = await _gw.initialMessage();
        if (first != null) unawaited(_opened(first));
      }
      final ok = await _gw.requestPermission();
      enabled.value = ok;
      if (!ok) return;
      await _save(await _gw.getToken());
    } catch (e) {
      debugPrint('push start: $e');
    }
  }

  Future<void> _save(String? t) async {
    if (t == null || t.isEmpty) return;
    if (await _register(t)) _token = t;
  }

  void _foreground(Map<String, dynamic> d) {
    final p = TillPush.fromData(d);
    if (p?.type == 'pos_test') {
      testReceived.value++;
      return;
    }
    if (p == null || !p.isOnlineOrder) return;
    unawaited(_syncOrders());
  }

  Future<void> _opened(Map<String, dynamic> d) async {
    final p = TillPush.fromData(d);
    if (p == null || !p.isOnlineOrder) return;
    await _syncOrders();
    await onOpenOrder?.call(p);
  }

  /// Sign-out / device reset / revoke: remove this till from the server's list (best effort, before the credentials go) and forget the token.
  /// [server] false when the credentials are already dead (revoked): only forget locally — a call would just 401 again.
  Future<void> stop({bool server = true}) async {
    if (server && _token != null) await _register(null);
    _token = null;
    enabled.value = false;
    try {
      await _gw.deleteToken();
    } catch (_) {}
  }

  @override
  void onInit() {
    super.onInit();
    // The capability list may arrive after the shell opened (first start after a server upgrade): start as soon as `tillPush` shows up.
    _caps = ever<Set<String>>(ServerCapabilities.features, (_) => unawaited(start()));
  }

  Worker? _caps;

  @override
  void onClose() {
    _caps?.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    super.onClose();
  }
}
