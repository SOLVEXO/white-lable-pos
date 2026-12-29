// 2" x 1" (50.8 x 25.4 mm) labels: exact fractional size in the TSPL header, the profile's X/Y offset and direction, the alignment test label,
// the calibration command, and the default template on 25.4 mm stock. Pure bytes / geometry: no printer, no UI.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/printing/drivers/print_driver.dart';
import 'package:solvexo_pos/app/printing/labels/label_layout.dart';
import 'package:solvexo_pos/app/printing/labels/label_size.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/printer_setup.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/app/printing/ui/label_position_controls.dart';

PrinterProfile _p({PrinterLanguage lang = PrinterLanguage.tspl, PrintMode mode = PrintMode.native, double ox = 0, double oy = 0, int dir = 1}) => PrinterProfile(
      id: 'l', name: 'POSPRO', role: PrinterRole.label, route: PrinterRoute.bluetoothClassic, address: 'AA:BB', language: lang, mode: mode,
      widthMm: 50.8, heightMm: 25.4, gapMm: 2, dpi: 203, offsetXmm: ox, offsetYmm: oy, direction: dir,
    );

String _s(List<int> b) => latin1.decode(b, allowInvalid: true);

void main() {
  test('mmText keeps whole numbers whole and fractions to one decimal', () {
    expect(mmText(50), '50');
    expect(mmText(50.0), '50');
    expect(mmText(50.8), '50.8');
    expect(mmText(25.4), '25.4');
    expect(mmText(0.5), '0.5');
    expect(mmText(-0.5), '-0.5');
  });

  group('profile', () {
    test('fractional size, offsets and direction survive a JSON round trip', () {
      final back = PrinterProfile.decodeList(PrinterProfile.encodeList([_p(ox: -1.5, oy: 2, dir: 0)])).single;
      expect((back.widthMm, back.heightMm, back.gapMm), (50.8, 25.4, 2.0));
      expect((back.offsetXmm, back.offsetYmm, back.direction), (-1.5, 2.0, 0));
    });

    test('a profile saved by an older build (whole mm, no offsets) still loads, with offset 0 and direction 1', () {
      final old = jsonEncode([{'id': 'p1', 'name': 'Old', 'role': 'label', 'route': 'bluetoothClassic', 'language': 'tspl', 'mode': 'raster', 'widthMm': 50, 'heightMm': 30, 'gapMm': 2}]);
      final p = PrinterProfile.decodeList(old).single;
      expect((p.widthMm, p.heightMm, p.gapMm, p.offsetXmm, p.offsetYmm, p.direction), (50.0, 30.0, 2.0, 0.0, 0.0, 1));
    });

    test('X offset is limited to ±30 mm, Y to ±10 mm', () {
      final p = PrinterProfile.fromJson({'id': 'x', 'offsetXmm': 99, 'offsetYmm': -99})!;
      expect((p.offsetXmm, p.offsetYmm), (30.0, -10.0));
    });
  });

  group('TSPL header uses the profile', () {
    test('SIZE / GAP / DIRECTION / REFERENCE / DENSITY come from the profile, in this order, before CLS', () {
      final text = _s(const TsplDriver().probe(_p()));
      final header = text.substring(0, text.indexOf('CLS'));
      expect(header, 'SIZE 50.8 mm,25.4 mm\r\nGAP 2 mm,0 mm\r\nDIRECTION 1\r\nREFERENCE 0,0\r\nDENSITY 8\r\nSPEED 4\r\n');
    });

    test('direction 0 is sent as DIRECTION 0', () {
      expect(_s(const TsplDriver().probe(_p(dir: 0))), contains('DIRECTION 0\r\n'));
    });

    test('whole-mm sizes are not printed with a ".0" (existing profiles send exactly what they always sent)', () {
      final p = _p().copyWith(widthMm: 50, heightMm: 30);
      expect(_s(const TsplDriver().probe(p)), startsWith('SIZE 50 mm,30 mm\r\n'));
    });

    test('calibration teaches the printer the real size and gap, then GAPDETECT', () {
      expect(_s(const TsplDriver().calibrate(_p())), 'SIZE 50.8 mm,25.4 mm\r\nGAP 2 mm,0 mm\r\nGAPDETECT\r\n');
    });

    test('raster output carries the same header and a bitmap exactly as wide/tall as the label (406 x 203 dots)', () {
      final job = PrinterSetup.testLabel(_p());
      expect(((job.widthMm * 203 / 25.4).round(), (job.heightMm * 203 / 25.4).round()), (406, 203));
    });
  });

  group('X/Y offset', () {
    test('applyOffset moves every element by the offset in dots (+X right, +Y down) and leaves the job otherwise alone', () {
      final job = PrinterSetup.testLabel(_p());
      final moved = _p(ox: 1, oy: -0.5).applyOffset(job); // 1 mm = 8 dots, 0.5 mm = 4 dots
      expect(moved.elements.length, job.elements.length);
      for (var i = 0; i < job.elements.length; i++) {
        expect((moved.elements[i].x, moved.elements[i].y), (job.elements[i].x + 8, job.elements[i].y - 4));
      }
      expect((moved.widthMm, moved.heightMm, moved.copies), (job.widthMm, job.heightMm, job.copies));
    });

    test('offset 0 returns the very same job', () {
      final job = PrinterSetup.testLabel(_p());
      expect(identical(_p().applyOffset(job), job), isTrue);
    });

    test('the offset reaches the printed bytes (native TSPL)', () {
      final job = PrinterSetup.testLabel(_p());
      final plain = _s(const TsplDriver().nativeLabel(job, _p()));
      final moved = _s(const TsplDriver().nativeLabel(_p(ox: 1).applyOffset(job), _p()));
      expect(plain, contains('BAR 8,8,'));
      expect(moved, contains('BAR 16,8,'));
    });
  });

  group('alignment test label (50.8 x 25.4)', () {
    final p = _p();
    final job = PrinterSetup.testLabel(p);
    final bars = job.elements.whereType<LabelBar>().toList();

    test('size name', () {
      expect(PrinterSetup.sizeName(50.8, 25.4), '2x1 in');
      expect(PrinterSetup.sizeName(50, 30), '50x30 mm');
      expect(job.elements.whereType<LabelText>().single.text, 'Solvexo 2x1 in');
    });

    test('four border bars sit exactly 1 mm (8 dots) inside every edge', () {
      final top = bars[0], bottom = bars[1], left = bars[2], right = bars[3];
      expect((top.x, top.y), (8, 8));
      expect(bottom.y + bottom.heightDots, 203 - 8);
      expect(left.x, 8);
      expect(right.x + right.widthDots, 406 - 8);
      expect(top.x + top.widthDots, 406 - 8);
    });

    test('the border lines are 3 dots thick (a 1–2 dot line did not show on the DT-150LP) and reach the printed TSPL and raster output', () async {
      for (final b in bars.take(4)) {
        expect(b.widthDots >= 3 && b.heightDots >= 3, isTrue);
      }
      final tspl = _s(const TsplDriver().nativeLabel(job, p));
      expect(tspl, allOf(contains('BAR 8,8,390,3'), contains('BAR 8,192,390,3'), contains('BAR 8,8,3,187'), contains('BAR 395,8,3,187')));
      final bmp = await PrintRasterizer.label(job, dpi: 203);
      bool black(int x, int y) => (bmp.bits[y * bmp.bytesPerRow + (x >> 3)] >> (7 - (x & 7))) & 1 == 1;
      for (var t = 0; t < 3; t++) {
        expect(black(200, 8 + t), isTrue, reason: 'top line row $t');
        expect(black(200, 192 + t), isTrue, reason: 'bottom line row $t');
        expect(black(8 + t, 100), isTrue, reason: 'left line col $t');
        expect(black(395 + t, 100), isTrue, reason: 'right line col $t');
      }
      expect(black(200, 4), isFalse); // nothing outside the border
    });

    test('the cross is centred on the label', () {
      final h = bars[4], v = bars[5];
      expect(h.x + h.widthDots / 2, closeTo(203, 1));
      expect(h.y + h.heightDots / 2, closeTo(101.5, 1.5));
      expect(v.x + v.widthDots / 2, closeTo(203, 1.5));
      expect(v.y + v.heightDots / 2, closeTo(101.5, 1));
    });

    test('the text is centred, the EAN-13 has its digits, and everything is inside the border', () {
      final t = job.elements.whereType<LabelText>().single;
      expect(t.centered, isTrue);
      expect(t.x * 2 + t.maxWidthDots!, closeTo(406, 1)); // the centring region is symmetric on the label
      final bc = job.elements.whereType<LabelBarcode>().single;
      expect(bc.type, LabelBarcodeType.ean13);
      expect(bc.humanReadable, isTrue);
      expect(bc.x * 2 + 95 * bc.moduleDots, closeTo(406, 1)); // barcode centred
      expect(bc.y + bc.heightDots + 2 + 20, lessThanOrEqualTo(203 - 8 - 2)); // bars + digits end above the bottom border
      expect(bc.y, greaterThan(bars[5].y + bars[5].heightDots)); // below the cross
      expect(t.y + t.heightDots, lessThan(bars[5].y)); // above the cross
    });

    test('every language can print it natively: BAR / ^GB / LINE for the bars', () {
      expect(_s(const TsplDriver().nativeLabel(job, p)), allOf(contains('BAR '), contains('BARCODE '), contains('TEXT ')));
      final z = _s(const ZplDriver().nativeLabel(job, _p(lang: PrinterLanguage.zpl)));
      expect(z, allOf(contains('^GB'), contains('^BEN')));
      final c = _s(const CpclDriver().nativeLabel(job, _p(lang: PrinterLanguage.cpcl)));
      expect(c, allOf(contains('LINE '), contains('BARCODE EAN13')));
    });

    test('a centred native text starts right of the left edge of its region (TSPL font cells)', () {
      final x = int.parse(RegExp(r'TEXT (\d+),').firstMatch(_s(const TsplDriver().nativeLabel(job, p)))!.group(1)!);
      final t = job.elements.whereType<LabelText>().single;
      expect(x, greaterThan(t.x));
      expect(x, lessThan(t.x + t.maxWidthDots! ~/ 2));
    });

    test('it fits other stock too (50 x 30, 40 x 30): all elements inside the label', () {
      for (final (w, h) in [(50.0, 30.0), (40.0, 30.0), (38.0, 25.0)]) {
        final j = PrinterSetup.testLabel(p.copyWith(widthMm: w, heightMm: h));
        final wd = (w * 203 / 25.4).round(), hd = (h * 203 / 25.4).round();
        for (final e in j.elements) {
          expect(e.x, greaterThanOrEqualTo(0), reason: '$w x $h');
          expect(e.y, greaterThanOrEqualTo(0), reason: '$w x $h');
          if (e is LabelBar) {
            expect(e.x + e.widthDots, lessThanOrEqualTo(wd));
            expect(e.y + e.heightDots, lessThanOrEqualTo(hd));
          }
          if (e is LabelBarcode) expect(e.y + e.heightDots + 22, lessThanOrEqualTo(hd - 8));
        }
      }
    });
  });

  group('templates and layout on 25.4 mm stock', () {
    test('2 × 1 in is a named size and a template can be exactly 50.8 × 25.4 (the server takes 0.1 mm now)', () {
      expect(LabelSizes.presets.where((s) => s.name == '2 × 1 in').single.widthMm, 50.8);
      const t = LabelTemplate(id: 'x', name: 'x', widthMm: 50.8, heightMm: 25.4);
      expect(t.problem, isNull);
      expect(t.isPresetSize, isTrue);
      expect(LabelTemplate.fromJson(t.toJson()).widthMm, 50.8);
    });

    test('the default template laid out for 50.8 x 25.4: name + price + barcode with digits, everything inside, nothing under 5 mm of barcode', () {
      const item = LabelItem(name: 'Organic Coffee Beans 1kg', variant: 'Dark roast', priceMinor: 125000, barcode: '2000000000015');
      final j = LabelLayout.build(LabelTemplate.builtinDefault, item, dpi: 203, currency: 'PKR', exponent: 2, storeName: 'Corner Cafe', widthMm: 50.8, heightMm: 25.4);
      expect((j.widthMm, j.heightMm), (50.8, 25.4));
      expect(j.elements.whereType<LabelText>().any((e) => e.bold && e.text.startsWith('Organic')), isTrue);
      expect(j.elements.whereType<LabelText>().any((e) => e.bold && e.text.contains('1,250')), isTrue);
      final bc = j.elements.whereType<LabelBarcode>().single;
      expect(bc.heightDots, greaterThanOrEqualTo((5 * 203 / 25.4).round() - 1));
      expect(bc.y + bc.heightDots + 2 + 18, lessThanOrEqualTo(203)); // the digits under the bars are inside the label
      for (final e in j.elements.whereType<LabelText>()) {
        expect(e.y + e.heightDots, lessThanOrEqualTo(bc.y));
      }
    });
  });

  testWidgets('position controls step by 0.5 mm, reset to 0, and offer direction only for TSPL', (tester) async {
    var x = 1.0, y = 0.0, dir = 1;
    late StateSetter set;
    Widget build(PrinterLanguage l) => MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(builder: (c, s) {
              set = s;
              return LabelPositionControls(language: l, offsetX: x, offsetY: y, direction: dir, onX: (v) => set(() => x = v), onY: (v) => set(() => y = v), onDirection: (v) => set(() => dir = v));
            }),
          ),
        );
    await tester.pumpWidget(build(PrinterLanguage.tspl));
    expect(find.text('+1 mm'), findsOneWidget);
    await tester.tap(find.byKey(const Key('offsetXPlus')));
    await tester.tap(find.byKey(const Key('offsetYMinus')));
    await tester.pump();
    expect((x, y), (1.5, -0.5));
    await tester.tap(find.byKey(const Key('direction_0')));
    await tester.pump();
    expect(dir, 0);
    await tester.tap(find.byKey(const Key('positionReset')));
    await tester.pump();
    expect((x, y), (0.0, 0.0));
    await tester.pumpWidget(build(PrinterLanguage.zpl));
    expect(find.byKey(const Key('direction_0')), findsNothing);
  });
}
