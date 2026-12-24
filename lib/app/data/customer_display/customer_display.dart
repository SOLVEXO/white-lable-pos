/// L4 — customer-facing display protocol. The till PUBLISHES a [CustomerDisplayState]; a paired second screen (another device, or the secondary
/// display of an Android POS) RENDERS it. The state carries only what the customer may see: item names, quantities, line totals, totals, the
/// payment QR and the store's branding — never costs, employee names, PINs or customer contact details.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

enum DisplayMode { idle, cart, payment, thanks }

class DisplayLine {
  const DisplayLine({required this.name, required this.qty, required this.total, this.note});
  final String name, qty, total;
  final String? note;
  Map<String, dynamic> toJson() => {'name': name, 'qty': qty, 'total': total, if (note != null) 'note': note};
  factory DisplayLine.fromJson(Map<String, dynamic> j) => DisplayLine(name: '${j['name']}', qty: '${j['qty']}', total: '${j['total']}', note: j['note'] as String?);
}

class CustomerDisplayState {
  const CustomerDisplayState({
    this.mode = DisplayMode.idle,
    this.lines = const [],
    this.subtotal,
    this.discount,
    this.tax,
    this.total,
    this.paymentQr,
    this.paymentLabel,
    this.change,
    this.storeName,
    this.logoUrl,
    this.message,
    this.seq = 0,
  });

  final DisplayMode mode;
  final List<DisplayLine> lines;
  final String? subtotal, discount, tax, total, paymentQr, paymentLabel, change, storeName, logoUrl, message;

  /// grows with every publish so a receiver ignores a late, older message
  final int seq;

  static const idle = CustomerDisplayState();

  CustomerDisplayState copyWith({int? seq}) => CustomerDisplayState(
        mode: mode, lines: lines, subtotal: subtotal, discount: discount, tax: tax, total: total, paymentQr: paymentQr, paymentLabel: paymentLabel,
        change: change, storeName: storeName, logoUrl: logoUrl, message: message, seq: seq ?? this.seq,
      );

  /// The same screen with the payment QR (and its "Scan to pay …" line) on it.
  CustomerDisplayState withPayment({required String qr, required String label}) => CustomerDisplayState(
        mode: DisplayMode.payment, lines: lines, subtotal: subtotal, discount: discount, tax: tax, total: total, paymentQr: qr, paymentLabel: label,
        change: change, storeName: storeName, logoUrl: logoUrl, message: message, seq: seq,
      );

  Map<String, dynamic> toJson() => {
        'v': 1, 'seq': seq, 'mode': mode.name, 'lines': [for (final l in lines) l.toJson()],
        if (subtotal != null) 'subtotal': subtotal, if (discount != null) 'discount': discount, if (tax != null) 'tax': tax, if (total != null) 'total': total,
        if (paymentQr != null) 'paymentQr': paymentQr, if (paymentLabel != null) 'paymentLabel': paymentLabel, if (change != null) 'change': change,
        if (storeName != null) 'storeName': storeName, if (logoUrl != null) 'logoUrl': logoUrl, if (message != null) 'message': message,
      };

  String encode() => jsonEncode(toJson());

  /// null = not a message of this protocol (wrong shape / a version we do not know): the receiver keeps what it shows.
  static CustomerDisplayState? decode(String raw) {
    try {
      final j = jsonDecode(raw);
      if (j is! Map || j['v'] != 1) return null;
      return CustomerDisplayState(
        mode: DisplayMode.values.firstWhere((m) => m.name == j['mode'], orElse: () => DisplayMode.idle),
        lines: [for (final x in (j['lines'] as List? ?? const [])) if (x is Map) DisplayLine.fromJson(x.cast<String, dynamic>())],
        subtotal: j['subtotal'] as String?, discount: j['discount'] as String?, tax: j['tax'] as String?, total: j['total'] as String?,
        paymentQr: j['paymentQr'] as String?, paymentLabel: j['paymentLabel'] as String?, change: j['change'] as String?,
        storeName: j['storeName'] as String?, logoUrl: j['logoUrl'] as String?, message: j['message'] as String?,
        seq: (j['seq'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}

/// How a state travels. Implementations: LAN (the till as a tiny server, the display as a client), server relay (fallback when the two devices
/// cannot see each other) and the in-memory one below (tests, and a display on the SAME device). None is required for selling: a failed publish
/// is dropped silently — the customer screen is never allowed to slow or block the sale.
abstract class DisplayTransport {
  Future<void> publish(String pairCode, String message);
  Stream<String> subscribe(String pairCode);
}

class InMemoryDisplayTransport implements DisplayTransport {
  final _channels = <String, StreamController<String>>{};
  StreamController<String> _c(String code) => _channels.putIfAbsent(code, () => StreamController<String>.broadcast());
  @override
  Future<void> publish(String pairCode, String message) async => _c(pairCode).add(message);
  @override
  Stream<String> subscribe(String pairCode) => _c(pairCode).stream;
}

/// 6-digit pairing code shown on the display and typed (or scanned) on the till. [rand] is injectable for tests.
String newPairCode(int Function(int max) rand) => rand(1000000).toString().padLeft(6, '0');

/// The till side: turns cart changes into published states, numbering them. Publishing is fire-and-forget (errors swallowed).
class CustomerDisplayPublisher {
  CustomerDisplayPublisher(this._transport, this.pairCode);
  final DisplayTransport _transport;
  final String pairCode;
  int _seq = 0;
  CustomerDisplayState last = CustomerDisplayState.idle;

  void show(CustomerDisplayState s) {
    last = s.copyWith(seq: ++_seq);
    unawaited(_transport.publish(pairCode, last.encode()).catchError((_) {}));
  }

  void idle({String? storeName, String? logoUrl}) => show(CustomerDisplayState(storeName: storeName, logoUrl: logoUrl));
  void thanks({String? storeName, String? logoUrl, String? message}) => show(CustomerDisplayState(mode: DisplayMode.thanks, storeName: storeName, logoUrl: logoUrl, message: message ?? 'Thank you!'));
}

/// The display side: keeps the newest state, drops older / unknown messages.
class CustomerDisplayReceiver {
  CustomerDisplayReceiver(DisplayTransport transport, String pairCode) {
    _sub = transport.subscribe(pairCode).listen((raw) {
      final s = CustomerDisplayState.decode(raw);
      if (s == null || s.seq <= _state.seq && _state.seq != 0) return;
      _state = s;
      _out.add(s);
    });
  }
  late final StreamSubscription<String> _sub;
  final _out = StreamController<CustomerDisplayState>.broadcast();
  CustomerDisplayState _state = CustomerDisplayState.idle;
  CustomerDisplayState get state => _state;
  Stream<CustomerDisplayState> get states => _out.stream;
  Future<void> dispose() async {
    await _sub.cancel();
    await _out.close();
  }
}


/// FIX-3: the payment QR that is on the till's screen right now (Raast), mirrored on the customer display with the amount and "Scan to pay".
/// Set while the QR is open and waiting, cleared the moment it is paid, cancelled, expired or the screen goes away.
class PaymentQrBroadcast {
  PaymentQrBroadcast._();
  static final ValueNotifier<({String payload, String amount})?> current = ValueNotifier(null);
  static void show({required String payload, required String amount}) => current.value = (payload: payload, amount: amount);
  static void clear() => current.value = null;
}
