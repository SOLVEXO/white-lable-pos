import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:solvexo_pos/app/data/customer_display/customer_display.dart';
import 'package:solvexo_pos/app/modules/customer_display/customer_display_view.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// L4 — the till's side of the Android secondary display (our own Kotlin in `SecondDisplay.kt`). On any other platform, or a device with no
/// second screen, every call quietly does nothing.
class SecondDisplayBridge implements DisplayTransport {
  SecondDisplayBridge({MethodChannel? channel}) : _ch = channel ?? const MethodChannel('solvexo/second_display');
  final MethodChannel _ch;

  static bool get supported => !kIsWeb && Platform.isAndroid;

  Future<bool> available() async {
    if (!supported) return false;
    try {
      return await _ch.invokeMethod<bool>('available') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> show() async {
    try {
      await _ch.invokeMethod<void>('show');
    } catch (_) {}
  }

  Future<void> hide() async {
    try {
      await _ch.invokeMethod<void>('hide');
    } catch (_) {}
  }

  @override
  Future<void> publish(String pairCode, String message) async {
    try {
      await _ch.invokeMethod<void>('push', message);
    } catch (_) {}
  }

  @override
  Stream<String> subscribe(String pairCode) => const Stream.empty();
}

/// Runs in the SECOND Flutter engine (started by SecondDisplay.kt): draws the canvas and listens for states pushed by the till.
@pragma('vm:entry-point')
void secondDisplayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('solvexo/second_display_state');
  final notifier = ValueNotifier<CustomerDisplayState>(CustomerDisplayState.idle);
  ch.setMethodCallHandler((call) async {
    if (call.method == 'state') {
      final s = CustomerDisplayState.decode(call.arguments as String);
      if (s != null) notifier.value = s;
    }
  });
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light,
    home: Scaffold(body: ValueListenableBuilder<CustomerDisplayState>(valueListenable: notifier, builder: (_, s, _) => CustomerDisplayCanvas(state: s))),
  ));
}
