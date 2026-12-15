// P3 — label templates, the shared layout (preview = print), native TSPL/ZPL/CPCL bytes, batching + cancel, A4 sticker-sheet plan and PDF.
// Layout / byte goldens: test/golden_printing/label_*.txt (UPDATE_GOLDEN=1 rewrites, review the diff). flutter_test draws text with the Ahem
// font, so raster digests pin LAYOUT only.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/printing/drivers/print_driver.dart';
import 'package:solvexo_pos/app/printing/labels/label_layout.dart';
import 'package:solvexo_pos/app/printing/labels/label_print_service.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/labels/sticker_sheet.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';

import 'framework_test.dart' show FakeTransport;
import 'golden_bytes.dart';

const _item = LabelItem(name: 'Organic Coffee Beans 1kg', variant: 'Dark roast', priceMinor: 125000, barcode: '2000000000015', sku: 'COF-1', lot: 'L42', qty: 3);
PrinterProfile _p({int w = 50, int h = 30, PrinterLanguage lang = PrinterLanguage.tspl, PrintMode mode = PrintMode.native}) =>
    PrinterProfile(id: 'l1', name: 'POSPRO', role: PrinterRole.label, route: PrinterRoute.network, address: '10.0.0.5:9100', language: lang, mode: mode, widthMm: w, heightMm: h, dpi: 203);

String dumpJob(LabelJob j) {
  final b = StringBuffer('${j.widthMm}x${j.heightMm}mm copies=${j.copies}\n');
  for (final e in j.elements) {
    switch (e) {
      case LabelText():
        b.writeln('T ${e.x},${e.y} h=${e.heightDots}${e.bold ? ' bold' : ''} w<=${e.maxWidthDots} "${e.text}"');
      case LabelBarcode():
        b.writeln('B ${e.x},${e.y} ${e.type.name} ${e.value} h=${e.heightDots} m=${e.moduleDots}');
    }
  }
  return b.toString();
}

void expectGoldenText(String name, String actual) {
  final f = File('test/golden_printing/$name.txt');
  if (Platform.environment['UPDATE_GOLDEN'] == '1') {
    f.writeAsStringSync(actual);
    return;
  }
  expect(f.existsSync(), isTrue, reason: 'missing golden $name — run with UPDATE_GOLDEN=1');
  expect(actual, f.readAsStringSync(), reason: '$name changed');
}

LabelJob _build(LabelTemplate t, {LabelItem item = _item, int dpi = 203, int? w, int? h}) => LabelLayout.build(t, item, dpi: dpi, currency: 'PKR', exponent: 2, storeName: 'Corner Cafe', widthMm: w, heightMm: h);

void main() {
  group('templates', () {
    test('JSON round trip keeps every field; the built-in default is valid and default', () {
      const t = LabelTemplate(id: 'a', name: 'Tiny', widthMm: 38, heightMm: 25, barcodeType: LabelBarcodeType.code128, showStoreName: false, showSku: true, showLot: true, showExpiry: true, isDefault: true);
      expect(LabelTemplate.decodeList(LabelTemplate.encodeList([t])).single, t);
      expect(LabelTemplate.builtinDefault.problem, isNull);
      expect(LabelTemplate.builtinDefault.isDefault, isTrue);
    });
    test('the brief\'s four sizes are presets; sizes outside the limits are refused in words', () {
      expect(LabelTemplate.presetSizes, [(40, 30), (50, 30), (38, 25), (50, 25)]);
      expect(const LabelTemplate(id: 'x', name: 'n', widthMm: 5).problem, contains('Width'));
      expect(const LabelTemplate(id: 'x', name: 'n', heightMm: 300).problem, contains('Height'));
      expect(const LabelTemplate(id: 'x', name: '  ').problem, contains('name'));
      expect(const LabelTemplate(id: 'x', name: 'n', widthMm: 60, heightMm: 40).isPresetSize, isFalse);
    });
    test('garbage in the stored JSON gives no templates (the default is used), not a crash', () {
      expect(LabelTemplate.decodeList('not json'), isEmpty);
      expect(LabelTemplate.decodeList('{"a":1}'), isEmpty);
      expect(LabelTemplate.decodeList(null), isEmpty);
    });
  });

  group('barcode choice', () {
    test('EAN-13 only when the digits are a valid EAN-13; otherwise Code 128; none → the SKU as Code 128', () {
      const t = LabelTemplate(id: 'a', name: 'a');
      expect(resolveBarcode(t, _item).type, LabelBarcodeType.ean13);
      expect(resolveBarcode(t, const LabelItem(name: 'n', priceMinor: 1, barcode: '2000000000016')).type, LabelBarcodeType.code128); // bad check digit
      expect(resolveBarcode(t, const LabelItem(name: 'n', priceMinor: 1, barcode: 'ABC-123')).value, 'ABC-123');
      final s = resolveBarcode(t, const LabelItem(name: 'n', priceMinor: 1, sku: 'TEA-1'));
      expect((s.value, s.type, s.fromSku), ('TEA-1', LabelBarcodeType.code128, true));
      expect(resolveBarcode(t, const LabelItem(name: 'n', priceMinor: 1)).value, isNull);
      expect(resolveBarcode(const LabelTemplate(id: 'a', name: 'a', barcodeType: LabelBarcodeType.code128), _item).type, LabelBarcodeType.code128);
    });
  });

  group('layout (same code draws the preview and the print)', () {
    for (final (w, h) in LabelTemplate.presetSizes) {
      test('$w × $h mm default template: elements stay inside the label and the barcode keeps ≥ 6 mm', () {
        final j = _build(LabelTemplate.builtinDefault.copyWith(widthMm: w, heightMm: h, showSku: true, showLot: true));
        final wd = (w * 203 / 25.4).round(), hd = (h * 203 / 25.4).round();
        for (final e in j.elements) {
          expect(e.x, greaterThanOrEqualTo(0));
          expect(e.y, greaterThanOrEqualTo(0));
          if (e is LabelBarcode) {
            final mods = e.type == LabelBarcodeType.ean13 ? 95 : 100;
            expect(e.x + (e.type == LabelBarcodeType.ean13 ? mods * e.moduleDots : 0), lessThanOrEqualTo(wd));
            expect(e.y + e.heightDots, lessThan(hd));
            expect(e.heightDots, greaterThanOrEqualTo((6 * 203 / 25.4).round() - 1));
          }
        }
        expect(j.elements.whereType<LabelBarcode>(), hasLength(1));
        expect(j.elements.whereType<LabelText>().any((e) => e.bold && e.text.startsWith('Organic')), isTrue);
        expectGoldenText('label_layout_${w}x$h', dumpJob(j));
      });
    }
    test('price is the store currency in minor units (PKR 1,250.00), never a float guess', () {
      final j = _build(LabelTemplate.builtinDefault);
      expect(j.elements.whereType<LabelText>().any((e) => e.text.contains('1,250.00')), isTrue);
      final jpy = LabelLayout.build(LabelTemplate.builtinDefault, const LabelItem(name: 'n', priceMinor: 1500, barcode: '2000000000015'), dpi: 203, currency: 'JPY', exponent: 0);
      expect(jpy.elements.whereType<LabelText>().any((e) => e.text.contains('1,500') && !e.text.contains('.')), isTrue);
    });
    test('switches: no price / variant / store name when off; SKU, lot and expiry only when asked and present', () {
      final off = _build(LabelTemplate.builtinDefault.copyWith(showPrice: false, showVariant: false, showStoreName: false));
      final t = off.elements.whereType<LabelText>().map((e) => e.text).join('|');
      expect(t, isNot(contains('1,250')));
      expect(t, isNot(contains('Dark roast')));
      expect(t, isNot(contains('Corner')));
      final on = _build(LabelTemplate.builtinDefault.copyWith(showSku: true, showLot: true, showExpiry: true), item: LabelItem(name: 'n', priceMinor: 1, sku: 'S1', lot: 'L9', expiry: DateTime(2027, 3, 9), barcode: '2000000000015'));
      expect(on.elements.whereType<LabelText>().map((e) => e.text).join('|'), contains('SKU S1   Lot L9   Exp 2027-03-09'));
    });
    test('a small label drops the optional rows (extra line, store, variant) before the barcode shrinks; name, price and barcode stay', () {
      final j = _build(LabelTemplate.builtinDefault.copyWith(widthMm: 38, heightMm: 25, showSku: true, showLot: true));
      final texts = j.elements.whereType<LabelText>().map((e) => e.text).toList();
      expect(texts.any((t) => t.startsWith('SKU')), isFalse);
      expect(texts.any((t) => t.contains('1,250')), isTrue);
      expect(texts.any((t) => t.startsWith('Organic')), isTrue);
      expect(j.elements.whereType<LabelBarcode>(), hasLength(1));
    });
    test('long names are cut to the label width; an item with nothing scannable prints without a barcode', () {
      final j = _build(LabelTemplate.builtinDefault, item: LabelItem(name: 'X' * 200, priceMinor: 1));
      expect(j.elements.whereType<LabelText>().firstWhere((e) => e.bold && e.text.startsWith('X')).text.length, lessThan(60));
      expect(j.elements.whereType<LabelBarcode>(), isEmpty);
    });
    test('the same inputs always give the same label (deterministic)', () {
      expect(dumpJob(_build(LabelTemplate.builtinDefault)), dumpJob(_build(LabelTemplate.builtinDefault)));
    });
    test('urdu names force raster (native fonts cannot print them)', () {
      expect(_build(LabelTemplate.builtinDefault, item: const LabelItem(name: 'دودھ پتی', priceMinor: 1, barcode: '2000000000015')).needsRaster, isTrue);
      expect(_build(LabelTemplate.builtinDefault).needsRaster, isFalse);
    });
  });

  group('bytes (native + raster) for the default template', () {
    final job = LabelLayout.build(LabelTemplate.builtinDefault.copyWith(showSku: true), _item, dpi: 203, currency: 'PKR', exponent: 2, storeName: 'Corner Cafe', copies: 3);
    test('TSPL native', () => expectGoldenBytes('label_tspl_native', const TsplDriver().nativeLabel(job, _p())));
    test('ZPL native', () => expectGoldenBytes('label_zpl_native', const ZplDriver().nativeLabel(job, _p(lang: PrinterLanguage.zpl))));
    test('CPCL native', () => expectGoldenBytes('label_cpcl_native', const CpclDriver().nativeLabel(job, _p(lang: PrinterLanguage.cpcl))));
    for (final l in PrinterLanguage.values.where((l) => l != PrinterLanguage.escpos)) {
      test('${l.name} raster is selected by the profile and its size is label-sized', () async {
        final p = _p(lang: l, mode: PrintMode.raster);
        final svc = LabelPrintService(dispatcher: PrintDispatcher(network: FakeTransport(), platform: PrintPlatform.android));
        final bytes = await svc.encode(job, p);
        expect(bytes, isNotEmpty);
        final bmp = await PrintRasterizer.label(job, dpi: 203);
        expect(bmp.width, 400); // 50 mm @ 203 dpi
        expect(bmp.height, 240);
        expectGoldenText('label_raster_${l.name}', '${bmp.width}x${bmp.height} ${bitsDigest(bmp.bits)}\n');
      });
    }
  });

  group('batches: safe job sizes, progress, cancel, failure', () {
    PrintDispatcher disp(FakeTransport t) => PrintDispatcher(network: t, platform: PrintPlatform.android, reconnectDelay: Duration.zero);
    const items = [LabelItem(name: 'A', priceMinor: 100, barcode: '2000000000015', qty: 120), LabelItem(name: 'B', priceMinor: 200, barcode: '2000000000022', qty: 7)];

    test('120 + 7 copies become jobs of at most 50 copies, in item order, summing to 127', () {
      final svc = LabelPrintService(dispatcher: disp(FakeTransport()));
      final jobs = svc.jobs(LabelTemplate.builtinDefault, items, profile: _p(), currency: 'PKR', exponent: 2);
      expect(jobs.map((j) => j.copies), [50, 50, 20, 7]);
      expect(LabelPrintService.totalLabels(items), 127);
    });
    test('a full run sends every job once, reports progress, and always disconnects', () async {
      final t = FakeTransport();
      final svc = LabelPrintService(dispatcher: disp(t));
      final seen = <int>[];
      final r = await svc.print(profile: _p(), jobs: svc.jobs(LabelTemplate.builtinDefault, items, profile: _p(), currency: 'PKR', exponent: 2), onProgress: (s, _) => seen.add(s));
      expect(r.ok, isTrue);
      expect((r.sent, r.total), (127, 127));
      expect(seen, [0, 50, 100, 120, 127]);
      expect(t.writes, hasLength(4));
      expect(t.disconnects, t.connects);
    });
    test('Cancel stops BEFORE the next job: what was sent stays sent, nothing more', () async {
      final t = FakeTransport();
      final svc = LabelPrintService(dispatcher: disp(t));
      var cancel = false;
      final r = await svc.print(
        profile: _p(),
        jobs: svc.jobs(LabelTemplate.builtinDefault, items, profile: _p(), currency: 'PKR', exponent: 2),
        onProgress: (s, _) {
          if (s >= 50) cancel = true;
        },
        shouldCancel: () => cancel,
      );
      expect(r.cancelled, isTrue);
      expect(r.ok, isFalse);
      expect((r.sent, r.total), (50, 127));
      expect(t.writes, hasLength(1));
    });
    test('a printer failure stops the batch with the plain-language reason and the count already printed', () async {
      final t = FakeTransport(writeOk: false);
      final svc = LabelPrintService(dispatcher: disp(t));
      final r = await svc.print(profile: _p(), jobs: svc.jobs(LabelTemplate.builtinDefault, items, profile: _p(), currency: 'PKR', exponent: 2));
      expect(r.error, contains('not accepted'));
      expect(r.sent, 0);
      expect(t.writes, hasLength(1));
    });
    test('the label printer\'s own size wins over the design size (the roll in the printer is what it is)', () {
      final svc = LabelPrintService(dispatcher: disp(FakeTransport()));
      final j = svc.jobs(LabelTemplate.builtinDefault, [_item], profile: _p(w: 40, h: 30), currency: 'PKR', exponent: 2);
      expect((j.single.widthMm, j.single.heightMm), (40, 30));
    });
  });

  group('A4 sticker sheets', () {
    test('65 / 40 / 24 per sheet; every cell sits inside the A4 page', () {
      expect(StickerSheetLayout.all.map((l) => l.perSheet), [65, 40, 24]);
      for (final l in StickerSheetLayout.all) {
        for (final i in [0, l.cols - 1, l.perSheet - l.cols, l.perSheet - 1]) {
          final (x, y) = l.cell(i);
          expect(x + l.labelWmm, lessThanOrEqualTo(210.01), reason: '${l.id} cell $i');
          expect(y + l.labelHmm, lessThanOrEqualTo(297.01), reason: '${l.id} cell $i');
          expect(x, greaterThan(0));
          expect(y, greaterThan(0));
        }
      }
    });
    test('the start position skips used cells and the rest continues on new sheets', () {
      final l = StickerSheetLayout.byId('a4-24');
      final plan = planSheets(l, 30, startIndex: 20); // 4 fit on page 1 (cells 20–23), 24 on page 2, 2 on page 3
      expect(plan.map((p) => p.length), [4, 24, 2]);
      expect(plan.first.first, (20, 0));
      expect(plan[1].first, (0, 4));
      expect(plan.expand((p) => p).map((e) => e.$2), List.generate(30, (i) => i));
      expect(planSheets(l, 0), isEmpty);
      expect(planSheets(l, 3, startIndex: 999).first.first.$1, 23); // clamped to the last cell, the rest goes on the next sheet
    });
    test('the PDF has one page per planned sheet and starts as a PDF', () async {
      final l = StickerSheetLayout.byId('a4-40');
      final pdf = await StickerSheetPdf.build(layout: l, template: LabelTemplate.builtinDefault, items: const [LabelItem(name: 'A', priceMinor: 100, barcode: '2000000000015', qty: 45), LabelItem(name: 'B', priceMinor: 200, sku: 'B-1', qty: 5)], currency: 'PKR', exponent: 2, startIndex: 10);
      expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
      final pages = RegExp(r'/Type\s*/Page[^s]').allMatches(String.fromCharCodes(pdf)).length;
      expect(pages, planSheets(l, 50, startIndex: 10).length); // 30 on page 1 + 20 on page 2
      expect(pages, 2);
    });
  });
}
