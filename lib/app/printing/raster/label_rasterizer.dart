import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/raster/barcode_encoder.dart';
import 'package:solvexo_pos/utils/receipt_logo.dart';

/// Draws jobs into the 1-bit [LogoBitmap] every driver's image command takes (Floyd–Steinberg, like the receipt logo). What this
/// produces is exactly the dots that print — the label preview shows the same bitmap.
class PrintRasterizer {
  PrintRasterizer._();

  static Future<LogoBitmap> _finish(ui.PictureRecorder rec, int w, int h) async {
    final img = await rec.endRecording().toImage(w, h);
    final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    img.dispose();
    // dither() pads the width up to a multiple of 8 (padding is white)
    return ReceiptLogo.dither(data!.buffer.asUint8List(), w, h);
  }

  static void _white(ui.Canvas c, int w, int h) => c.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), ui.Paint()..color = const ui.Color(0xFFFFFFFF));

  static TextPainter _painter(String text, int heightDots, bool bold, int? maxWidth) => TextPainter(
        text: TextSpan(text: text, style: TextStyle(color: const ui.Color(0xFF000000), fontSize: heightDots.toDouble(), fontWeight: bold ? FontWeight.w700 : FontWeight.w500, height: 1.0)),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: (maxWidth ?? 100000).toDouble());

  /// A label: [widthDots] × [heightDots] canvas.
  static Future<LogoBitmap> label(LabelJob job, {required int dpi}) async {
    final w = (job.widthMm * dpi / 25.4).round();
    final h = (job.heightMm * dpi / 25.4).round();
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    _white(c, w, h);
    for (final e in job.elements) {
      switch (e) {
        case LabelText():
          _painter(e.text, e.heightDots, e.bold, e.maxWidthDots ?? (w - e.x)).paint(c, ui.Offset(e.x.toDouble(), e.y.toDouble()));
        case LabelBarcode():
          final modules = e.type == LabelBarcodeType.ean13 ? BarcodeEncoder.ean13(e.value) : BarcodeEncoder.code128(e.value);
          final paint = ui.Paint()..color = const ui.Color(0xFF000000);
          var x = e.x.toDouble();
          // runs of bars are drawn as one rect so no hairline seams appear between adjacent modules
          var i = 0;
          while (i < modules.length) {
            if (!modules[i]) {
              i++;
              x += e.moduleDots;
              continue;
            }
            var j = i;
            while (j < modules.length && modules[j]) {
              j++;
            }
            c.drawRect(ui.Rect.fromLTWH(x, e.y.toDouble(), (j - i) * e.moduleDots.toDouble(), e.heightDots.toDouble()), paint);
            x += (j - i) * e.moduleDots;
            i = j;
          }
          if (e.humanReadable) {
            final tp = _painter(e.value, 18, false, null);
            tp.paint(c, ui.Offset(e.x + (modules.length * e.moduleDots - tp.width) / 2, e.y + e.heightDots + 2));
          }
      }
    }
    return _finish(rec, w, h);
  }

  /// Plain lines of text (receipts / documents / the Urdu path): [widthDots] wide, as tall as the text needs. Lines are word-wrapped with
  /// the platform's own text shaping, so right-to-left scripts come out correctly.
  static Future<LogoBitmap> lines(List<RasterLine> lines, {required int widthDots}) async {
    final painters = <(TextPainter?, double, String?, double)>[];
    var y = 0.0;
    for (final l in lines) {
      if (l.qr != null) {
        final side = (widthDots * 0.5).clamp(120, 300).toDouble();
        painters.add((null, y, l.qr, side));
        y += side + 8;
        continue;
      }
      final tp = TextPainter(
        text: TextSpan(text: l.text.isEmpty ? ' ' : l.text, style: TextStyle(color: const ui.Color(0xFF000000), fontSize: l.size, fontWeight: l.bold ? FontWeight.w700 : FontWeight.w500, height: 1.15, fontFamily: l.mono ? 'monospace' : null, fontFamilyFallback: const ['Courier', 'Menlo', 'Noto Naskh Arabic', 'Noto Nastaliq Urdu'])),
        textDirection: RegExp(r'[\u0590-\u08FF\uFB1D-\uFEFF]').hasMatch(l.text) ? ui.TextDirection.rtl : ui.TextDirection.ltr,
        textAlign: l.align,
      )..layout(minWidth: widthDots.toDouble(), maxWidth: widthDots.toDouble());
      painters.add((tp, y, null, 0));
      y += tp.height;
    }
    final h = y.ceil().clamp(1, 20000);
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    _white(c, widthDots, h);
    for (final (tp, py, qr, side) in painters) {
      if (tp != null) {
        tp.paint(c, ui.Offset(0, py));
      } else if (qr != null) {
        c.save();
        c.translate((widthDots - side) / 2, py);
        QrPainter(data: qr, version: QrVersions.auto, gapless: false, eyeStyle: const QrEyeStyle(color: ui.Color(0xFF000000)), dataModuleStyle: const QrDataModuleStyle(color: ui.Color(0xFF000000)))
            .paint(c, ui.Size(side, side));
        c.restore();
      }
    }
    return _finish(rec, widthDots, h);
  }
}

class RasterLine {
  const RasterLine(this.text, {this.size = 24, this.bold = false, this.align = TextAlign.left, this.mono = false}) : qr = null;

  /// A QR code, centred.
  const RasterLine.qr(String payload)
      : text = '',
        size = 0,
        bold = false,
        align = TextAlign.center,
        mono = false,
        qr = payload;
  final String? qr;

  /// Monospace, so column-aligned rows (label … amount) line up.
  final bool mono;
  final String text;
  final double size;
  final bool bold;
  final TextAlign align;
}
