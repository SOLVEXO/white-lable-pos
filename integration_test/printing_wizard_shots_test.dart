// Screenshot pass for the P1 printer framework (Printers list + add-printer wizard) on the iOS simulator — real rendering, FAKE transports (no sockets,
// no Bluetooth, no API). usage: tool/shoot.sh integration_test/printing_wizard_shots_test.dart docs/printing_p1_screens light
// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:integration_test/integration_test.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';
import 'package:solvexo_pos/app/printing/ui/add_printer_wizard.dart';
import 'package:solvexo_pos/app/printing/ui/printers_sheet.dart';
import 'package:solvexo_pos/core/design/design.dart';

import '../test/printing/framework_test.dart' show FakeTransport;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    await settle(t);
    print('SHOT $name');
    for (var i = 0; i < 16; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tapKey(WidgetTester t, String k) async {
    await t.ensureVisible(find.byKey(Key(k)));
    await t.tap(find.byKey(Key(k)));
    await settle(t);
  }

  testWidgets('P1 wizard screens', (t) async {
    SharedPreferences.setMockInitialValues({});
    final net = FakeTransport();
    final svc = ThermalPrinterService(transport: FakeTransport(), networkTransport: net, reconnectDelay: Duration.zero, platform: PrintPlatform.ios);
    await svc.init();
    Future<void> show(Widget w) async {
      await t.pumpWidget(const SizedBox()); // dispose the previous GetMaterialApp (it keeps its navigator + home otherwise)
      Get.reset();
      await t.pumpWidget(ResponsiveSizer(key: UniqueKey(), builder: (_, __, ___) => GetMaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.light, home: Scaffold(body: SafeArea(child: w)))));
      await settle(t);
    }

    await show(PrintersSheet(service: svc));
    await shot(t, '01_printers_empty');
    await show(AddPrinterWizard(service: svc));
    await shot(t, '02_role');
    await tapKey(t, 'role-label');
    await shot(t, '03_route_ios');
    await tapKey(t, 'route-network');
    await t.enterText(find.byKey(const Key('netHost')), '192.168.1.60');
    await shot(t, '04_find_network');
    await tapKey(t, 'netNext');
    await shot(t, '05_printer_type');
    await tapKey(t, 'preset-pospro_label');
    await shot(t, '06_test_and_calibrate');
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('wizardTest')));
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await shot(t, '07_test_label_sent');
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('wizardDetect')));
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await shot(t, '08_auto_detect_probe');
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('wizardSave')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await show(PrintersSheet(service: svc));
    await shot(t, '09_printers_list');
  });
}
