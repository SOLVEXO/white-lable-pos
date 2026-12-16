import 'dart:ui' as ui;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/native_font.dart';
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
  /// [nativeFonts]: draw the text the way the printer's built-in font does (fixed-pitch cells, no bold, cut at the label edge) — the preview of a
  /// native-mode print. Raster prints use the default proportional font.
  static Future<LogoBitmap> label(LabelJob job, {required int dpi, bool nativeFonts = false}) async {
    final w = (job.widthMm * dpi / 25.4).round();
    final h = (job.heightMm * dpi / 25.4).round();
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    _white(c, w, h);
    for (final e in job.elements) {
      switch (e) {
        case LabelText():
          if (nativeFonts) {
            _nativeText(c, e, w);
          } else {
            final tp = _painter(e.text, e.heightDots, e.bold, e.maxWidthDots ?? (w - e.x));
            final dx = e.centered && e.maxWidthDots != null ? ((e.maxWidthDots! - tp.width) / 2).clamp(0, e.maxWidthDots!.toDouble()).toDouble() : 0.0;
            tp.paint(c, ui.Offset(e.x + dx, e.y.toDouble()));
          }
        case LabelBar():
          c.drawRect(ui.Rect.fromLTWH(e.x.toDouble(), e.y.toDouble(), e.widthDots.toDouble(), e.heightDots.toDouble()), ui.Paint()..color = const ui.Color(0xFF000000));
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

  /// One character per fixed cell of the printer's built-in font (see [NativeFont]); what runs past the label edge is simply not printed.
  static void _nativeText(ui.Canvas c, LabelText e, int labelW) {
    final f = NativeFont.pick(e.heightDots);
    var x = e.centered && e.maxWidthDots != null ? e.x + ((e.maxWidthDots! - e.text.runes.length * f.charW) ~/ 2).clamp(0, e.maxWidthDots!) : e.x;
    for (final r in e.text.runes) {
      final ch = String.fromCharCode(r);
      if (x + f.charW > labelW) break;
      if (ch.trim().isNotEmpty) {
        final tp = TextPainter(
          text: TextSpan(text: ch, style: TextStyle(color: const ui.Color(0xFF000000), fontSize: f.charH * 0.85, fontFamily: 'monospace', fontFamilyFallback: const ['Courier', 'Menlo'], height: 1.0)),
          textDirection: ui.TextDirection.ltr,
        )..layout();
        tp.paint(c, ui.Offset(x + (f.charW - tp.width) / 2, e.y + (f.charH - tp.height) / 2));
      }
      x += f.charW;
    }
  }

  /// Receipt-shaped content (text lines, QR codes, barcodes, bitmaps such as the store logo): [widthDots] wide, as tall as the content needs. Text is
  /// word-wrapped with the platform's own text shaping, so right-to-left scripts (Urdu) come out correctly.
  static Future<LogoBitmap> lines(List<RasterLine> lines, {required int widthDots}) async {
    final items = <(double y, void Function(ui.Canvas c) paint)>[];
    var y = 0.0;
    for (final l in lines) {
      switch (l.kind) {
        case RasterKind.gap:
          y += l.size;
        case RasterKind.qr:
          final count = QrCode.fromData(data: l.text, errorCorrectLevel: QrErrorCorrectLevel.L).moduleCount;
          final side = (count * l.modulePx).toDouble();
          final top = y;
          items.add((top, (c) {
            c.save();
            c.translate(((widthDots - side) / 2).floorToDouble(), top);
            QrPainter(
              data: l.text,
              version: QrVersions.auto,
              errorCorrectionLevel: QrErrorCorrectLevel.L,
              gapless: true,
              eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: ui.Color(0xFF000000)),
              dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: ui.Color(0xFF000000)),
            ).paint(c, ui.Size(side, side));
            c.restore();
          }));
          y += side;
        case RasterKind.barcode:
          final modules = BarcodeEncoder.code128(l.text, forceSetB: true);
          final w = modules.length * l.modulePx;
          final left = ((widthDots - w) / 2).floorToDouble();
          final top = y;
          final label = _painter(l.text, 20, false, widthDots);
          items.add((top, (c) {
            _bars(c, modules, left, top, l.modulePx, l.barHeight);
            label.paint(c, ui.Offset(((widthDots - label.width) / 2).floorToDouble(), top + l.barHeight + 2));
          }));
          y += l.barHeight + 2 + label.height;
        case RasterKind.bitmap:
          final b = l.bitmap!;
          final img = await _toImage(b);
          final top = y;
          items.add((top, (c) {
            c.drawImage(img, ui.Offset(((widthDots - b.width) / 2).floorToDouble(), top), ui.Paint()..filterQuality = ui.FilterQuality.none);
          }));
          y += b.height + 4;
        case RasterKind.row:
          final right = _rowPainter(l.value, l.size, l.bold, TextAlign.right, widthDots * 0.6);
          final leftMax = (widthDots - right.width - 12).clamp(40, widthDots).toDouble();
          final left = _rowPainter(l.text, l.size, l.bold, TextAlign.left, leftMax);
          final top = y;
          final rowH = left.height > right.height ? left.height : right.height;
          items.add((top, (c) {
            left.paint(c, ui.Offset(0, top));
            right.paint(c, ui.Offset(widthDots - right.width, top));
          }));
          y += rowH + 4;
        case RasterKind.rule:
          final top = y + 4;
          items.add((top, (c) => c.drawRect(ui.Rect.fromLTWH(0, top, widthDots.toDouble(), 2), ui.Paint()..color = const ui.Color(0xFF000000))));
          y += 10;
        case RasterKind.text:
          final tp = TextPainter(
            text: TextSpan(text: l.text.isEmpty ? ' ' : l.text, style: TextStyle(color: const ui.Color(0xFF000000), fontSize: l.size, fontWeight: l.bold ? FontWeight.w700 : FontWeight.w500, height: 1.15, fontFamily: l.mono ? 'monospace' : null, fontFamilyFallback: const ['Courier', 'Menlo', 'Noto Naskh Arabic', 'Noto Nastaliq Urdu'])),
            textDirection: _rtl(l.text) ? ui.TextDirection.rtl : ui.TextDirection.ltr,
            textAlign: l.align,
          )..layout(minWidth: widthDots.toDouble(), maxWidth: widthDots.toDouble());
          final top = y;
          items.add((top, (c) => tp.paint(c, ui.Offset(0, top))));
          y += tp.height;
      }
    }
    final h = y.ceil().clamp(1, 20000);
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    _white(c, widthDots, h);
    for (final (_, paint) in items) {
      paint(c);
    }
    return _finish(rec, widthDots, h);
  }

  /// Paragraph direction by the FIRST strong letter (as the Unicode bidi algorithm does): "Thank you! شکریہ" is left-to-right, "شکریہ Thank you" is not.
  static bool _rtl(String t) {
    for (final r in t.runes) {
      if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A) || (r >= 0xC0 && r <= 0x24F)) return false;
      if ((r >= 0x0590 && r <= 0x08FF) || (r >= 0xFB1D && r <= 0xFEFF)) return true;
    }
    return false;
  }

  /// One cell of a two-column row: its own text direction (an Urdu name flows right-to-left, the amount stays left-to-right).
  static TextPainter _rowPainter(String text, double size, bool bold, TextAlign align, double maxWidth) => TextPainter(
        text: TextSpan(text: text.isEmpty ? ' ' : text, style: TextStyle(color: const ui.Color(0xFF000000), fontSize: size, fontWeight: bold ? FontWeight.w700 : FontWeight.w500, height: 1.15, fontFamilyFallback: const ['Noto Naskh Arabic', 'Noto Nastaliq Urdu'])),
        textDirection: _rtl(text) ? ui.TextDirection.rtl : ui.TextDirection.ltr,
        textAlign: align,
      )..layout(maxWidth: maxWidth);

  static void _bars(ui.Canvas c, List<bool> modules, double left, double top, int modulePx, int height) {
    final paint = ui.Paint()..color = const ui.Color(0xFF000000);
    var x = left;
    var i = 0;
    while (i < modules.length) {
      if (!modules[i]) {
        i++;
        x += modulePx;
        continue;
      }
      var j = i;
      while (j < modules.length && modules[j]) {
        j++;
      }
      c.drawRect(ui.Rect.fromLTWH(x, top, (j - i) * modulePx.toDouble(), height.toDouble()), paint);
      x += (j - i) * modulePx;
      i = j;
    }
  }

  /// The 1-bit bitmap as PNG bytes (the A4 sticker sheet embeds the very dots the label printer would print).
  static Future<Uint8List> png(LogoBitmap b) async {
    final img = await _toImage(b);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    return data!.buffer.asUint8List();
  }

  static Future<ui.Image> _toImage(LogoBitmap b) {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(b.toRgba(), b.width, b.height, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }
}

enum RasterKind { text, qr, barcode, bitmap, gap, row, rule }

class RasterLine {
  const RasterLine(this.text, {this.size = 24, this.bold = false, this.align = TextAlign.left, this.mono = false})
      : kind = RasterKind.text,
        value = '',
        modulePx = 0,
        barHeight = 0,
        bitmap = null;

  /// A QR code, centred; [modulePx] dots per module (the native receipt uses 4 on 58 mm and 5 on 80 mm paper).
  const RasterLine.qr(String payload, {this.modulePx = 5})
      : kind = RasterKind.qr,
        value = '',
        text = payload,
        size = 0,
        bold = false,
        align = TextAlign.center,
        mono = false,
        barHeight = 0,
        bitmap = null;

  /// A Code 128 (set B) barcode with its text underneath, centred.
  const RasterLine.barcode(String value, {this.modulePx = 2, this.barHeight = 60})
      : kind = RasterKind.barcode,
        value = '',
        text = value,
        size = 0,
        bold = false,
        align = TextAlign.center,
        mono = false,
        bitmap = null;

  /// An existing 1-bit bitmap (the store logo), centred at its own size.
  const RasterLine.image(LogoBitmap this.bitmap)
      : kind = RasterKind.bitmap,
        value = '',
        text = '',
        size = 0,
        bold = false,
        align = TextAlign.center,
        mono = false,
        modulePx = 0,
        barHeight = 0;

  /// "label … value" on one row: the label wraps on the left, the value stays flush right (each cell picks its own text direction).
  const RasterLine.row(String label, this.value, {this.size = 24, this.bold = false})
      : kind = RasterKind.row,
        text = label,
        align = TextAlign.left,
        mono = false,
        modulePx = 0,
        barHeight = 0,
        bitmap = null;

  /// A full-width divider line.
  const RasterLine.rule()
      : kind = RasterKind.rule,
        text = '',
        value = '',
        size = 0,
        bold = false,
        align = TextAlign.left,
        mono = false,
        modulePx = 0,
        barHeight = 0,
        bitmap = null;

  /// Vertical space.
  const RasterLine.gap(double height)
      : kind = RasterKind.gap,
        value = '',
        text = '',
        size = height,
        bold = false,
        align = TextAlign.left,
        mono = false,
        modulePx = 0,
        barHeight = 0,
        bitmap = null;

  final RasterKind kind;
  final String text;

  /// The right-hand cell of a [RasterLine.row].
  final String value;
  final double size;
  final bool bold;
  final TextAlign align;

  /// Monospace, so column-aligned rows (label … amount) line up.
  final bool mono;
  final int modulePx;
  final int barHeight;
  final LogoBitmap? bitmap;
}
