// Raster receipts: the same content and order as the native ESC/POS receipt, with the logo, the receipt QR and the Code 128 receipt number inside
// the bitmap — 58 and 80 mm, including a receipt with Urdu product and customer names. Goldens: size + digest + a reviewable ASCII preview
// (test/golden_printing/raster_receipt_*.txt). Under UPDATE_GOLDEN=1 a PNG preview is written next to it.
//
// NOTE: flutter_test renders every glyph with the Ahem test font (solid boxes), so the goldens pin LAYOUT (rows, wrapping, QR/barcode/logo
// placement, direction), not letter shapes. Real glyph shaping (Urdu) is checked on the simulator (integration_test/printing_wizard_shots_test.dart).

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart' show PaperSize;
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/printing/raster/doc_raster.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';
import 'package:solvexo_pos/utils/receipt_escpos_builder.dart';
import 'package:solvexo_pos/utils/receipt_logo.dart';

import 'golden_bytes.dart';

const _logoUrl = 'https://example.test/logo.png';

/// A little 2-colour "logo": a 192×48 block pattern (stand-in for the dithered store logo).
LogoBitmap _logo(int paperMm) {
  final w = paperMm == 58 ? 192 : 288;
  final bits = Uint8List((w ~/ 8) * 48);
  for (var y = 0; y < 48; y++) {
    for (var x = 0; x < w; x++) {
      if (((x ~/ 12) + (y ~/ 12)).isEven) bits[y * (w ~/ 8) + (x >> 3)] |= 0x80 >> (x & 7);
    }
  }
  return LogoBitmap(width: w, height: 48, bits: bits);
}

ReceiptData _receipt({bool urdu = false, bool extras = true}) => ReceiptData(
      businessName: urdu ? 'چائے خانہ Corner Cafe' : 'Corner Cafe',
      address: '12 Long Street, Karachi',
      receiptNumber: 'POS-00042',
      dateText: 'Jan 5, 2026 10:00',
      cashier: 'Cal',
      customer: urdu ? 'محمد علی' : 'Walk-in',
      logoUrl: extras ? _logoUrl : null,
      lines: [
        ReceiptLine(name: urdu ? 'دودھ پتی چائے ایک کلو پیکٹ' : 'Organic coffee beans 1kg resealable bag', qtyAndPrice: '2 x PKR 1,500', total: 'PKR 3,000'),
        const ReceiptLine(name: 'Biscuits', qtyAndPrice: '1 x PKR 120', total: 'PKR 120', note: '1 refunded'),
      ],
      subtotal: 'PKR 3,120',
      tax: 'PKR 0',
      total: 'PKR 3,120',
      payments: const [ReceiptPaymentRow(label: 'Cash', amount: 'PKR 3,200', detail: 'Tendered PKR 3,200')],
      change: 'PKR 80',
      refunds: const [],
      footer: 'Thank you!',
      qrPayload: extras ? 'https://example.test/r/POS-00042' : null,
      barcodeData: extras ? 'POS-00042' : null,
    );

String _ascii(LogoBitmap b) {
  const bw = 6, bh = 12; // one character = 6×12 dots
  final out = StringBuffer();
  for (var y = 0; y < b.height; y += bh) {
    for (var x = 0; x < b.width; x += bw) {
      var on = 0, n = 0;
      for (var yy = y; yy < y + bh && yy < b.height; yy++) {
        for (var xx = x; xx < x + bw && xx < b.width; xx++) {
          n++;
          if (b.dot(xx, yy)) on++;
        }
      }
      final r = on / n;
      out.write(r > .6 ? '#' : r > .3 ? '+' : r > .08 ? '.' : ' ');
    }
    out.writeln();
  }
  return out.toString();
}

Future<void> _golden(String name, LogoBitmap b) async {
  final f = File('test/golden_printing/$name.txt');
  final actual = 'size ${b.width}x${b.height}\ndigest ${bitsDigest(b.bits)}\n${_ascii(b)}';
  if (Platform.environment['UPDATE_GOLDEN'] == '1') {
    f.writeAsStringSync(actual);
    final img = await _image(b);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    File('test/golden_printing/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    return;
  }
  expect(f.existsSync(), isTrue, reason: 'missing golden $name — run with UPDATE_GOLDEN=1');
  expect(actual, f.readAsStringSync(), reason: '$name changed');
}

Future<ui.Image> _image(LogoBitmap b) {
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(b.toRgba(), b.width, b.height, ui.PixelFormat.rgba8888, done.complete);
  return done.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ReceiptLogoStore.clear();
    ReceiptLogoStore.put(_logoUrl, 58, _logo(58));
    ReceiptLogoStore.put(_logoUrl, 80, _logo(80));
  });

  for (final mm in [58, 80]) {
    for (final urdu in [false, true]) {
      final name = 'raster_receipt_${mm}_${urdu ? 'urdu' : 'latin'}';
      testWidgets('$name: layout snapshot', (t) async {
        await t.runAsync(() async {
          final bmp = await PrintRasterizer.lines(DocRaster.receipt(_receipt(urdu: urdu), paperMm: mm), widthDots: mm == 58 ? 384 : 576);
          expect(bmp.width, mm == 58 ? 384 : 576);
          await _golden(name, bmp);
        });
      });
    }
  }

  testWidgets('content: logo, receipt QR and Code 128 are INSIDE the bitmap; each adds dots the same receipt without them lacks', (t) async {
    await t.runAsync(() async {
      for (final mm in [58, 80]) {
        final w = mm == 58 ? 384 : 576;
        final full = await PrintRasterizer.lines(DocRaster.receipt(_receipt(), paperMm: mm), widthDots: w);
        final bare = await PrintRasterizer.lines(DocRaster.receipt(_receipt(extras: false), paperMm: mm), widthDots: w);
        expect(full.height, greaterThan(bare.height + 100), reason: 'logo(48) + QR(≥100) + barcode(≥80) add height at $mm mm');
        final lines = DocRaster.receipt(_receipt(), paperMm: mm);
        expect(lines.first.kind, RasterKind.bitmap, reason: 'logo is the first thing, like the native receipt');
        expect(lines.any((l) => l.kind == RasterKind.qr && l.text == 'https://example.test/r/POS-00042' && l.modulePx == (mm == 58 ? 4 : 5)), isTrue);
        final bc = lines.lastWhere((l) => l.kind == RasterKind.barcode);
        expect((bc.text, bc.modulePx), ('POS-00042', mm == 58 ? 1 : 2));
      }
    });
  });

  test('order: the raster receipt lists the same things in the same order as the native ESC/POS receipt', () async {
    final data = _receipt();
    final native = String.fromCharCodes((await ReceiptEscPosBuilder.build(data: data, paperSize: PaperSize.mm80)).where((b) => b >= 32 && b < 127)).replaceAll(RegExp(r'\s+'), ' ');
    final lines = DocRaster.receipt(data, paperMm: 80);
    String sig(RasterLine l) => switch (l.kind) { RasterKind.row => l.text, RasterKind.text => l.text.trim(), _ => '' };
    final tokens = [for (final l in lines) sig(l)].where((s) => s.isNotEmpty && true).toList();
    var at = 0;
    for (final tok in tokens) {
      final t1 = tok.replaceAll(RegExp(r'\s+'), ' ');
      final key = t1.length > 18 ? t1.substring(0, 18) : t1; // the native text wraps long names
      final i = native.indexOf(key, at);
      expect(i, greaterThanOrEqualTo(0), reason: 'native receipt has "$key" after position $at');
      at = i;
    }
    // and the two QR / barcode payloads exist in both
    expect(native, contains('POS-00042'));
  });

  testWidgets('a long Urdu product name wraps inside its cell and never pushes the amount off the paper', (t) async {
    await t.runAsync(() async {
      final bmp = await PrintRasterizer.lines([RasterLine.row('دودھ پتی چائے ' * 8, 'PKR 3,000', size: 22)], widthDots: 384);
      expect(bmp.height, greaterThan(40)); // wrapped to several lines
      // the right-hand 100 dots hold the amount on the first row
      var dots = 0;
      for (var y = 0; y < 26; y++) {
        for (var x = 384 - 100; x < 384; x++) {
          if (bmp.dot(x, y)) dots++;
        }
      }
      expect(dots, greaterThan(50));
    });
  });
}
