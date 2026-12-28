// B2 — adding a Bluetooth printer ASKS for the permission, explains a refusal, offers Settings, never spins forever, and lists likely printers first.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';
import 'package:solvexo_pos/app/printing/transport/bluetooth_access.dart';
import 'package:solvexo_pos/app/printing/transport/printer_transport.dart';
import 'package:solvexo_pos/app/printing/ui/add_printer_wizard.dart';

import 'framework_test.dart' show FakeTransport;

class _Access implements BluetoothAccess {
  _Access(this.answers);
  final List<BtAccess> answers;
  int asked = 0, settings = 0;
  @override
  Future<BtAccess> request() async =>
      answers[asked++ < answers.length ? asked - 1 : answers.length - 1];
  @override
  Future<void> openSettings() async => settings++;
}

class _Bt extends FakeTransport {
  _Bt(this.devices, {this.hang = false});
  final List<PosPrinterOption> devices;
  final bool hang;
  @override
  Future<List<PosPrinterOption>> discover() => hang
      ? Future<List<PosPrinterOption>>.delayed(
          const Duration(hours: 1),
          () => const <PosPrinterOption>[],
        )
      : Future.value(devices);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('isLikelyPrinter: printers yes, headphones / phones no', () {
    for (final n in [
      'DT-150LP',
      'POS-58',
      'XP-365B',
      'BlueTooth Printer',
      'MTP-II',
      'Label Printer',
      'TSC TE210',
      'RPP02N',
    ]) {
      expect(isLikelyPrinter(n), isTrue, reason: n);
    }
    for (final n in [
      'AirPods Pro',
      'JBL Flip 5',
      'Galaxy Watch',
      'Car Audio',
      'Redmi Buds 4',
      '',
    ]) {
      expect(isLikelyPrinter(n), isFalse, reason: n);
    }
  });

  Future<void> open(
    WidgetTester t,
    _Access access,
    _Bt bt, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    Get.reset();
    SharedPreferences.setMockInitialValues({});
    final svc = ThermalPrinterService(
      transport: bt,
      networkTransport: FakeTransport(),
      reconnectDelay: Duration.zero,
      platform: PrintPlatform.android,
    );
    await svc.init();
    await t.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      ResponsiveSizer(
        builder: (_, __, ___) => GetMaterialApp(
          home: Scaffold(
            body: AddPrinterWizard(
              service: svc,
              btAccess: access,
              btSearchTimeout: timeout,
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await t.tap(find.byKey(const Key('role-label')));
    await t.pump();
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('route-bluetoothClassic')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await t.pump();
  }

  testWidgets(
    'permission refused: explained, with an Allow button that asks again',
    (t) async {
      final a = _Access([BtAccess.denied, BtAccess.granted]);
      await open(
        t,
        a,
        _Bt([PosPrinterOption(name: 'DT-150LP', address: 'AA:01')]),
      );
      expect(find.byKey(const Key('btProblem')), findsOneWidget);
      expect(find.text('Bluetooth permission needed'), findsOneWidget);
      await t.runAsync(() async {
        await t.tap(find.byKey(const Key('btAllow')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await t.pump();
      expect(a.asked, 2);
      expect(find.byKey(const Key('dev-AA:01')), findsOneWidget);
    },
  );

  testWidgets(
    'permission blocked ("don\'t ask again"): a "go to Settings" path',
    (t) async {
      final a = _Access([BtAccess.blocked]);
      await open(t, a, _Bt(const []));
      expect(find.text('Bluetooth permission is off'), findsOneWidget);
      await t.tap(find.byKey(const Key('btOpenSettings')));
      expect(a.settings, 1);
    },
  );

  testWidgets('Bluetooth off: says so, no spinner', (t) async {
    final bt = _Bt(const [])..enabled = false;
    await open(t, _Access([BtAccess.granted]), bt);
    expect(find.text('Bluetooth is off'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets(
    'a search that never answers ends with a message, not an endless spinner',
    (t) async {
      await open(
        t,
        _Access([BtAccess.granted]),
        _Bt(const [], hang: true),
        timeout: const Duration(milliseconds: 300),
      );
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
      await t.pump();
      expect(find.text('The search took too long'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );

  testWidgets(
    'only likely printers are listed; "Show all devices" reveals the rest',
    (t) async {
      await open(
        t,
        _Access([BtAccess.granted]),
        _Bt([
          PosPrinterOption(name: 'DT-150LP', address: 'AA:01'),
          PosPrinterOption(name: 'AirPods Pro', address: 'BB:02'),
          PosPrinterOption(name: 'JBL Flip', address: 'CC:03'),
        ]),
      );
      expect(find.byKey(const Key('dev-AA:01')), findsOneWidget);
      expect(find.byKey(const Key('dev-BB:02')), findsNothing);
      await t.tap(find.byKey(const Key('btShowAll')));
      await t.pump();
      expect(find.byKey(const Key('dev-BB:02')), findsOneWidget);
      expect(find.byKey(const Key('dev-CC:03')), findsOneWidget);
    },
  );
}
