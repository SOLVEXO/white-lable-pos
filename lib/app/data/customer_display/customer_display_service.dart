import 'dart:async';
import 'dart:math';

import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/customer_display/customer_display.dart';
import 'package:solvexo_pos/app/data/customer_display/display_transports.dart';
import 'package:solvexo_pos/app/data/customer_display/second_display.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/pos_home_controller.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/utils/money.dart';

/// What the customer may see of the cart — names, quantities, line totals, totals. No costs, no employee, no customer contact details.
CustomerDisplayState displayStateOf(PosHomeController c, {String? storeName, bool paying = false}) {
  if (!c.hasItems) return CustomerDisplayState(storeName: storeName);
  final lines = [for (final i in c.cartItems) DisplayLine(name: i.displayName, qty: i.qtyLabel, total: Money.format(i.lineTotal))];
  return CustomerDisplayState(
    mode: paying ? DisplayMode.payment : DisplayMode.cart,
    lines: lines,
    subtotal: Money.format(c.subtotal),
    discount: c.discountValue > 0 ? Money.format(c.discountValue) : null,
    tax: c.taxValue > 0 ? Money.format(c.taxValue) : null,
    total: Money.format(c.total),
    storeName: storeName,
  );
}

/// The till side of the customer display: when switched on it listens on the LAN, also publishes through the server relay, and pushes a state
/// whenever the cart changes (checked twice a second — no change to the sale code, and never in its way). Switched off = nothing runs.
class CustomerDisplayService {
  CustomerDisplayService({PosRepository? repository, Random? random}) : _repo = repository ?? PosRepository(), _rand = random ?? Random.secure();
  final PosRepository _repo;
  final Random _rand;

  static CustomerDisplayService? _shared;
  static CustomerDisplayService get shared => _shared ??= CustomerDisplayService();
  static set shared(CustomerDisplayService v) => _shared = v;

  static const _kOn = 'customer_display_on', _kCode = 'customer_display_code';

  final RxBool enabled = false.obs;
  final RxString code = ''.obs;
  final RxnString lanHost = RxnString();
  final RxnInt lanPort = RxnInt();
  final RxInt viewers = 0.obs;

  final SecondDisplayBridge _second = SecondDisplayBridge();
  final RxBool secondScreen = false.obs; // an Android POS with its own second display
  LanDisplayHost? _host;
  CustomerDisplayPublisher? _pub;
  Timer? _timer;
  String _lastSig = '';
  Timer? _thanksTimer;
  String _storeId = '';

  DisplayPairing get pairing => DisplayPairing(code: code.value, host: lanHost.value, port: lanPort.value);

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    code.value = p.getString(_kCode) ?? '';
    if (p.getBool(_kOn) == true) await setEnabled(true);
  }

  Future<void> setEnabled(bool on) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kOn, on);
    if (on) {
      if (code.value.isEmpty) await newCode();
      _storeId = await AppPreferences.getStoreId() ?? '';
      _host = LanDisplayHost(code: code.value);
      try {
        await _host!.start();
        lanPort.value = _host!.port;
        lanHost.value = await LanDisplayHost.localAddress();
      } catch (_) {
        lanPort.value = null; // no LAN socket (a permission, a platform): the relay still works
        _host = null;
      }
      secondScreen.value = await _second.available();
      if (secondScreen.value) await _second.show();
      _pub = CustomerDisplayPublisher(
        CompositeDisplayTransport([
          if (_host != null) _host!,
          if (secondScreen.value) _second,
          RelayDisplayTransport(put: (pair, s) => _repo.publishDisplay(_storeId, pair, s), get: (pair, since) => _repo.pollDisplay(_storeId, pair, since)),
        ]),
        code.value,
      );
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _tick());
      enabled.value = true;
      _lastSig = '';
      _tick();
    } else {
      _timer?.cancel();
      _thanksTimer?.cancel();
      await _host?.stop();
      if (secondScreen.value) await _second.hide();
      secondScreen.value = false;
      _host = null;
      _pub = null;
      lanPort.value = null;
      lanHost.value = null;
      enabled.value = false;
    }
  }

  Future<void> newCode() async {
    code.value = newPairCode(_rand.nextInt);
    await (await SharedPreferences.getInstance()).setString(_kCode, code.value);
    if (enabled.value) {
      await setEnabled(false);
      await setEnabled(true);
    }
  }

  String? _storeName;
  PosHomeController? get _c => Get.isRegistered<PosHomeController>() ? Get.find<PosHomeController>() : null;

  void _tick() {
    final c = _c;
    final pub = _pub;
    if (c == null || pub == null) return;
    viewers.value = _host?.connected ?? 0;
    _storeName ??= c.settings.value?.businessName;
    final paying = c.isChargingOrHolding.value;
    final sold = c.lastSale.value;
    if (!c.hasItems && sold != null && _lastSig != 'thanks:${sold.hashCode}' && !_lastSig.startsWith('idle-after')) {
      _lastSig = 'thanks:${sold.hashCode}';
      pub.thanks(storeName: _storeName);
      _thanksTimer?.cancel();
      _thanksTimer = Timer(const Duration(seconds: 6), () {
        _lastSig = 'idle-after:${sold.hashCode}';
        pub.idle(storeName: _storeName);
      });
      return;
    }
    if (_lastSig.startsWith('thanks:') && !c.hasItems) return; // let the thank-you show for its few seconds
    final qr = PaymentQrBroadcast.current.value;
    var s = displayStateOf(c, storeName: _storeName, paying: paying || qr != null);
    if (qr != null && s.mode == DisplayMode.payment) s = s.withPayment(qr: qr.payload, label: 'Scan to pay @a0'.trParams({'a0': qr.amount}));
    final sig = '${s.mode.name}|${s.total}|${s.paymentQr}|${s.discount}|${[for (final l in s.lines) '${l.name}${l.qty}${l.total}'].join(',')}';
    if (sig == _lastSig) return;
    _lastSig = sig;
    _thanksTimer?.cancel();
    pub.show(s);
  }

  Future<void> dispose() async => setEnabled(false);
}
