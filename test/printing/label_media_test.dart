// Media alignment: this firmware (DT-150LP) CENTRES the SIZE width on the 108 mm head. Where a label lands is predictable, and the user's X offset
// works inside the raster image (REFERENCE/SHIFT are ignored by this firmware), widening SIZE symmetrically so nothing is cut.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_preset.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/printer_setup.dart';
import 'package:solvexo_pos/app/printing/drivers/print_driver.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';

PrinterProfile _p({double w = 50.8, double ox = 0, MediaAlignment a = MediaAlignment.centred, double head = 108}) => PrinterProfile(
      id: 'l', name: 'DT-150LP', role: PrinterRole.label, route: PrinterRoute.bluetoothClassic, address: 'AA:BB', language: PrinterLanguage.tspl, mode: PrintMode.raster,
      widthMm: w, heightMm: 25.4, gapMm: 2, dpi: 203, offsetXmm: ox, headWidthMm: head, mediaAlignment: a,
    );

int _dots(double mm) => (mm * 203 / 25.4).round();

void main() {
  test('the DT-150LP preset is centred, 2 × 1 in, with the measured X offset −3.5 mm (this unit has its roll ~3.6 mm left of centre; the −9.5 mm idea is gone)', () {
    final pr = PrinterPresets.byId('pospro_label')!;
    expect((pr.mediaAlignment, pr.offsetXmm, pr.offsetYmm, pr.headWidthMm, pr.widthMm, pr.heightMm), (MediaAlignment.centred, -3.5, 0.0, 108.0, 50.8, 25.4));
    final p = pr.toProfile(id: 'x', name: 'n', route: PrinterRoute.bluetoothClassic, address: 'AA');
    expect((p.mediaAlignment, p.offsetXmm), (MediaAlignment.centred, -3.5));
    expect(PrinterPresets.byId('tsc')!.mediaAlignment, MediaAlignment.left);
  });

  test('alignment survives JSON; an older profile means left-aligned', () {
    expect(PrinterProfile.decodeList(PrinterProfile.encodeList([_p()])).single.mediaAlignment, MediaAlignment.centred);
    expect(PrinterProfile.fromJson({'id': 'x', 'role': 'label'})!.mediaAlignment, MediaAlignment.left);
  });

  test('where the sticker starts on the head: (head − SIZE) / 2 for 40, 50.8 and 101.6 mm; 0 on a left-aligned printer', () {
    expect(_p().mediaStartMm(40), 34);
    expect(_p().mediaStartMm(50.8), closeTo(28.6, 1e-9));
    expect(_p().mediaStartMm(101.6), closeTo(3.2, 1e-9));
    expect(_p(a: MediaAlignment.left).mediaStartMm(50.8), 0);
  });

  group('place(): offset 0 → the label is sent as is (the firmware centres it)', () {
    for (final w in [40.0, 50.8, 101.6]) {
      test('$w mm', () {
        final job = PrinterSetup.testLabel(_p(w: w));
        final r = _p(w: w).place(job);
        expect(r.profile.widthMm, w);
        expect(r.job.widthMm, w);
        expect([for (final e in r.job.elements) e.x], [for (final e in job.elements) e.x]);
      });
    }
  });

  test('a negative X offset moves the content LEFT inside the image; SIZE grows symmetrically, the sticker stays centred', () {
    final p = _p(ox: -3.6);
    final job = PrinterSetup.testLabel(p);
    final r = p.place(job);
    final pad = _dots(3.6);
    expect(r.profile.widthMm, closeTo((_dots(50.8) + 2 * pad) * 25.4 / 203, 0.06));
    expect((r.profile.offsetXmm, r.profile.offsetYmm), (0.0, 0.0)); // consumed: not applied twice
    expect(r.job.elements.first.x, job.elements.first.x + pad - pad); // pad (image margin) + offset (−pad) = unchanged origin: content at the left of the image
    // on the head: sticker starts (108−50.8)/2 = 28.6 mm; the content sits 3.6 mm further left, i.e. its left edge at 25.0 mm on the head
    final sizeStart = _p().mediaStartMm(r.profile.widthMm);
    final contentLeftOnHead = sizeStart + job.elements.first.x * 25.4 / 203 + (r.job.elements.first.x - job.elements.first.x) * 25.4 / 203;
    expect(contentLeftOnHead, closeTo(28.6 - 3.6 + job.elements.first.x * 25.4 / 203, 0.2));
  });

  test('a positive X offset moves the content RIGHT inside the image (origin = 2 × the shift)', () {
    final p = _p(ox: 2);
    final job = PrinterSetup.testLabel(p);
    final r = p.place(job);
    expect(r.job.elements.first.x - job.elements.first.x, 2 * _dots(2));
    expect(r.profile.widthMm, greaterThan(50.8 + 3.9));
  });

  test('the shift is limited to what the head can hold: ±(head − width) / 2 — nothing is ever cut', () {
    final p = _p(ox: 30, w: 101.6); // slack = 3.2 mm
    final r = p.place(PrinterSetup.testLabel(p));
    expect(r.profile.widthMm, lessThanOrEqualTo(108.05));
    final back = _p(ox: -30, w: 101.6).place(PrinterSetup.testLabel(_p(w: 101.6)));
    expect(back.profile.widthMm, lessThanOrEqualTo(108.05));
    expect(back.job.elements.every((e) => e.x >= 0), isTrue);
  });

  test('a left-aligned printer keeps the plain in-image shift', () {
    final p = _p(a: MediaAlignment.left, ox: 1);
    final job = PrinterSetup.testLabel(p);
    final r = p.place(job);
    expect(r.profile.widthMm, 50.8);
    expect(r.job.elements.first.x, job.elements.first.x + 8);
  });

  test('the printed TSPL: SIZE, a single bitmap at 0,0 and NO REFERENCE shift, with and without offset', () async {
    for (final o in [0.0, -3.6]) {
      final p = _p(ox: o);
      final placed = p.place(PrinterSetup.testLabel(p));
      final bytes = const TsplDriver().encodeLabel(placed.job, placed.profile, bitmap: await PrintRasterizer.label(placed.job, dpi: 203));
      final s = latin1.decode(bytes, allowInvalid: true);
      expect(s, contains('REFERENCE 0,0'));
      expect(s, contains('BITMAP 0,0,'));
      expect(s, o == 0 ? contains('SIZE 50.8 mm,25.4 mm') : isNot(contains('SIZE 50.8 mm')));
    }
  });
}
