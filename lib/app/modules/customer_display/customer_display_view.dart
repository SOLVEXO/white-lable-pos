import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:solvexo_pos/app/data/customer_display/customer_display.dart';
import 'package:solvexo_pos/app/data/customer_display/display_transports.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// Pure renderer of a [CustomerDisplayState] (also used on the Android secondary screen). Big text, high contrast, no controls.
class CustomerDisplayCanvas extends StatelessWidget {
  const CustomerDisplayCanvas({super.key, required this.state, this.connected = true});
  final CustomerDisplayState state;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final s = state;
    Widget body;
    switch (s.mode) {
      case DisplayMode.idle:
        body = Center(child: Text(s.storeName ?? 'Welcome'.tr, key: const Key('displayIdle'), textAlign: TextAlign.center, style: t.display.copyWith(color: p.textPrimary)));
      case DisplayMode.thanks:
        body = Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.favorite_rounded, size: 72, color: p.accent),
          const SizedBox(height: Space.s4),
          Text((s.message ?? 'Thank you!'.tr).tr, key: const Key('displayThanks'), textAlign: TextAlign.center, style: t.display.copyWith(color: p.textPrimary)),
        ]));
      case DisplayMode.cart:
      case DisplayMode.payment:
        body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: ListView(key: const Key('displayLines'), padding: const EdgeInsets.all(Space.s4), children: [
              for (final l in s.lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Space.s2),
                  child: Row(children: [
                    Expanded(child: Text(l.name, style: t.title.copyWith(color: p.textPrimary))),
                    Text('× ${l.qty}', style: t.title.copyWith(color: p.textSecondary)),
                    const SizedBox(width: Space.s4),
                    Text(l.total, style: t.title.copyWith(color: p.textPrimary)),
                  ]),
                ),
            ]),
          ),
          Container(
            color: p.surface,
            padding: const EdgeInsets.all(Space.s4),
            child: Column(children: [
              if (s.discount != null) _kv(context, 'Discount'.tr, '-${s.discount}'),
              if (s.tax != null) _kv(context, 'Tax'.tr, s.tax!),
              _kv(context, 'Total'.tr, s.total ?? '', big: true, key: const Key('displayTotal')),
              if (s.mode == DisplayMode.payment && s.paymentQr != null) ...[
                const SizedBox(height: Space.s3),
                QrImageView(key: const Key('displayQr'), data: s.paymentQr!, size: 200, backgroundColor: context.palette.qrLight),
                if (s.paymentLabel != null) Text(s.paymentLabel!, style: t.body),
              ],
              if (s.change != null) _kv(context, 'Change'.tr, s.change!),
            ]),
          ),
        ]);
    }
    return ColoredBox(
      color: p.background,
      child: SafeArea(
        child: Stack(children: [
          Positioned.fill(child: body),
          if (!connected) Positioned(top: Space.s2, right: Space.s2, child: Icon(Icons.wifi_off_rounded, color: p.textMuted)),
        ]),
      ),
    );
  }

  Widget _kv(BuildContext context, String k, String v, {bool big = false, Key? key}) {
    final p = context.palette;
    final style = (big ? context.type.display : context.type.title).copyWith(color: p.textPrimary);
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(k, style: style), Text(v, key: key, style: style)]);
  }
}

/// A device acting as the customer screen: connects to the till (LAN when the pairing has an address, always also through the server relay)
/// and shows what it publishes. Back (or a long press) leaves. Tests pass [transport].
class CustomerDisplayView extends StatefulWidget {
  const CustomerDisplayView({super.key, required this.pairing, this.transport, this.storeId});
  final DisplayPairing pairing;
  final DisplayTransport? transport;
  final String? storeId;
  @override
  State<CustomerDisplayView> createState() => _CustomerDisplayViewState();
}

class _CustomerDisplayViewState extends State<CustomerDisplayView> {
  CustomerDisplayReceiver? _rx;
  StreamSubscription<CustomerDisplayState>? _sub;
  CustomerDisplayState _state = CustomerDisplayState.idle;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final sid = widget.storeId ?? (await AppPreferences.getStoreId()) ?? '';
    final repo = widget.transport == null ? PosRepository() : null;
    final t = widget.transport ??
        CompositeDisplayTransport([
          if (widget.pairing.host != null && widget.pairing.port != null) LanDisplayClient(host: widget.pairing.host!, port: widget.pairing.port!),
          RelayDisplayTransport(put: (_, _) async => false, get: (pair, since) => repo!.pollDisplay(sid, pair, since)),
        ]);
    if (!mounted) return;
    final rx = CustomerDisplayReceiver(t, widget.pairing.code);
    _rx = rx;
    _sub = rx.states.listen((s) {
      if (mounted) setState(() => _state = s);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _rx?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: GestureDetector(key: const Key('displayScreen'), onLongPress: Get.back, child: CustomerDisplayCanvas(state: _state)),
      );
}
