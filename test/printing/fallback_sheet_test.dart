// P1.6 — a failed print offers system print (PDF), then share; never blocks.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:solvexo_pos/app/printing/pdf_fallback.dart';
import 'package:solvexo_pos/app/printing/ui/print_fallback_sheet.dart';

void main() {
  Future<void> pump(WidgetTester t, PdfFallbackOutput out) async {
    await t.binding.setSurfaceSize(const Size(500, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    Get.reset();
    await t.pumpWidget(ResponsiveSizer(
        builder: (_, __, ___) => GetMaterialApp(home: Scaffold(body: PrintFallbackSheet(message: "Couldn't reach the printer.", title: 'Receipt 7', pdf: () async => Uint8List.fromList([1, 2, 3]), output: out)))));
    await t.pump();
  }

  testWidgets('shows the reason, then runs system print with the PDF', (t) async {
    final log = <String>[];
    await pump(t, PdfFallbackOutput(systemPrint: (pdf, n) async { log.add('print $n ${pdf.length}'); return true; }, share: (pdf, n) async => log.add('share $n')));
    expect(find.text("Couldn't reach the printer."), findsOneWidget);
    await t.tap(find.byKey(const Key('fallbackSystemPrint')));
    await t.pump();
    expect(log, ['print Receipt 7 3']);
  });

  testWidgets('share is the second option; a failing dialog is reported in the sheet instead of crashing', (t) async {
    await pump(t, PdfFallbackOutput(systemPrint: (_, __) async => true, share: (_, __) async => throw Exception('no share sheet')));
    await t.tap(find.byKey(const Key('fallbackShare')));
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('fallbackError')), findsOneWidget);
    expect(find.textContaining('share sheet'), findsOneWidget);
  });

  test('headless (no overlay): offer() is a quiet no-op', () async {
    Get.reset();
    await PrintFallbackSheet.offer(message: 'x', title: 't', pdf: () async => Uint8List(0));
  });
}
