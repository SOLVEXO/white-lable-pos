// Screenshot pass for the P1 printer framework (Printers list + add-printer wizard) on the iOS simulator — real rendering, FAKE transports (no sockets,
// no Bluetooth, no API). usage: tool/shoot.sh integration_test/printing_wizard_shots_test.dart docs/printing_p1_screens light
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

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
import 'package:solvexo_pos/app/printing/raster/doc_raster.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';
import 'package:solvexo_pos/utils/receipt_logo.dart';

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

    // Raster receipt with Urdu names — the dots that will print, rendered with the device's real fonts.
    final logo = LogoBitmap(width: 192, height: 48, bits: Uint8List.fromList([for (var y = 0; y < 48; y++) for (var x = 0; x < 24; x++) (((x ~/ 2) + (y ~/ 12)).isEven ? 0xCC : 0x33)]));
    ReceiptLogoStore.put('https://example.test/logo.png', 58, logo);
    ReceiptLogoStore.put('https://example.test/logo.png', 80, logo);
    for (final mm in [58, 80]) {
      final d = ReceiptData(
        businessName: 'چائے خانہ Corner Cafe', address: '12 Long Street, Karachi', receiptNumber: 'POS-00042', dateText: 'Jan 5, 2026 10:00', cashier: 'Cal', customer: 'محمد علی',
        logoUrl: 'https://example.test/logo.png',
        lines: const [ReceiptLine(name: 'دودھ پتی چائے ایک کلو پیکٹ', qtyAndPrice: '2 x PKR 1,500', total: 'PKR 3,000'), ReceiptLine(name: 'Biscuits', qtyAndPrice: '1 x PKR 120', total: 'PKR 120')],
        subtotal: 'PKR 3,120', total: 'PKR 3,120', payments: const [ReceiptPaymentRow(label: 'Cash', amount: 'PKR 3,200')], change: 'PKR 80', refunds: const [], footer: 'Thank you! شکریہ',
        qrPayload: 'https://example.test/r/POS-00042', barcodeData: 'POS-00042',
      );
      final bmp = await PrintRasterizer.lines(DocRaster.receipt(d, paperMm: mm), widthDots: mm == 58 ? 384 : 576);
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(bmp.toRgba(), bmp.width, bmp.height, ui.PixelFormat.rgba8888, done.complete);
      final img = await done.future;
      await show(SingleChildScrollView(child: RawImage(image: img, fit: BoxFit.fitWidth, filterQuality: FilterQuality.none)));
      await shot(t, '1${mm == 58 ? 0 : 1}_raster_receipt_${mm}mm_urdu');
    }
  });
}
