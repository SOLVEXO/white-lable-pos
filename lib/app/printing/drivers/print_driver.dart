import 'dart:typed_data';

import 'package:solvexo_pos/app/printing/models/native_font.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/utils/receipt_logo.dart';

/// The language layer: turns jobs into the bytes one printer language understands. Pure (no I/O) so every byte is snapshot-testable.
/// Every driver has a RASTER path (the job as a 1-bit bitmap + that language's image command): the compatibility default for labels and
/// for any non-Latin text.
abstract class PrintDriver {
  const PrintDriver();
  PrinterLanguage get language;

  /// A finished job that prints [bitmap] [copies] times (label languages: one label per copy; ESC/POS: [copies] receipts, then feed/cut).
  List<int> raster(LogoBitmap bitmap, PrinterProfile p, {int copies = 1});

  /// A label drawn with the language's own text/barcode commands. ESC/POS has none ([supportsNativeLabels] false).
  bool get supportsNativeLabels => true;
  List<int> nativeLabel(LabelJob job, PrinterProfile p);

  /// A harmless one-label / short-slip job for the wizard's "auto-detect language". Never more than ONE label/slip.
  List<int> probe(PrinterProfile p);

  /// Label printers: make the printer measure the gap / black mark. Empty when the language has no such command.
  List<int> calibrate(PrinterProfile p);

  /// Picks raster or native for [job] on [p] and encodes it. Raster is forced by non-Latin text and by drivers without native labels.
  List<int> encodeLabel(LabelJob job, PrinterProfile p, {LogoBitmap? bitmap}) {
    if (!supportsNativeLabels || job.rasterOn(p)) {
      if (bitmap == null) throw StateError('raster output needs the rendered bitmap');
      return raster(bitmap, p, copies: job.copies);
    }
    return nativeLabel(job, p);
  }

  /// Command text → bytes. Keeps control characters (CR/LF end every TSPL/CPCL command); anything above Latin-1 becomes '?'. User text is
  /// sanitised separately by each driver BEFORE it is put into a command.
  static List<int> ascii(String s) => [for (final c in s.codeUnits) c > 255 ? 0x3F : c];
}

/// The bitmap as the profile wants it: optionally polarity-flipped ([PrinterProfile.invertImage]).
LogoBitmap _oriented(LogoBitmap b, PrinterProfile p) => p.invertImage ? LogoBitmap(width: b.width, height: b.height, bits: Uint8List.fromList([for (final v in b.bits) ~v & 0xFF])) : b;

int _dots(num mm, int dpi) => (mm * dpi / 25.4).round();

/// x of a centred text: [x] plus half of what is left of [regionW] after the text ([textW] dots wide); never left of [x].
int _centeredX(int x, int? regionW, int textW) => regionW == null ? x : x + ((regionW - textW) ~/ 2).clamp(0, regionW);

class EscPosDriver extends PrintDriver {
  const EscPosDriver();
  @override
  PrinterLanguage get language => PrinterLanguage.escpos;
  @override
  bool get supportsNativeLabels => false;
  @override
  List<int> nativeLabel(LabelJob job, PrinterProfile p) => throw UnsupportedError('ESC/POS printers print labels as raster');

  static const _bandRows = 128;

  /// `GS v 0`, split into bands so printers with a small receive buffer don't choke on tall jobs.
  @override
  List<int> raster(LogoBitmap source, PrinterProfile p, {int copies = 1}) {
    final b = _oriented(source, p);
    final out = <int>[];
    final w = b.bytesPerRow;
    for (var c = 0; c < copies.clamp(1, 99); c++) {
      out.addAll([0x1B, 0x40]); // ESC @
      for (var y = 0; y < b.height; y += _bandRows) {
        final rows = (b.height - y) < _bandRows ? b.height - y : _bandRows;
        out.addAll([0x1D, 0x76, 0x30, 0x00, w & 0xFF, w >> 8, rows & 0xFF, rows >> 8]);
        out.addAll(b.bits.sublist(y * w, (y + rows) * w));
      }
      out.addAll([0x1B, 0x64, 0x03]); // feed 3 lines
      if (p.cutter) out.addAll([0x1D, 0x56, 0x42, 0x00]); // partial cut
    }
    return out;
  }

  @override
  List<int> probe(PrinterProfile p) => [0x1B, 0x40, ...PrintDriver.ascii('ESC/POS OK\n'), 0x1B, 0x64, 0x03];

  @override
  List<int> calibrate(PrinterProfile p) => const [];
}

class TsplDriver extends PrintDriver {
  const TsplDriver();
  @override
  PrinterLanguage get language => PrinterLanguage.tspl;

  List<int> _header(PrinterProfile p, num wMm, num hMm) => PrintDriver.ascii('SIZE ${mmText(wMm)} mm,${mmText(hMm)} mm\r\n'
      '${p.blackMark ? 'BLINE ${mmText(p.gapMm)} mm,0 mm' : 'GAP ${mmText(p.gapMm)} mm,0 mm'}\r\n'
      'DIRECTION ${p.direction == 0 ? 0 : 1}\r\nREFERENCE 0,0\r\nDENSITY ${p.darkness.clamp(0, 15)}\r\nSPEED ${p.speed.clamp(1, 6)}\r\nCLS\r\n');

  List<int> _print(int copies) => PrintDriver.ascii('PRINT 1,${copies.clamp(1, 99)}\r\n');

  /// TSPL BITMAP: bit 0 = black dot, bit 1 = white — the opposite of our bitmap, so every byte is inverted.
  @override
  List<int> raster(LogoBitmap source, PrinterProfile p, {int copies = 1}) => _tsplRaster(_oriented(source, p), p, copies);

  List<int> _tsplRaster(LogoBitmap b, PrinterProfile p, int copies) => [
        ..._header(p, p.widthMm, p.heightMm == 0 ? 30 : p.heightMm),
        ...PrintDriver.ascii('BITMAP 0,0,${b.bytesPerRow},${b.height},0,'),
        for (final v in b.bits) ~v & 0xFF,
        ...PrintDriver.ascii('\r\n'),
        ..._print(copies),
      ];

  static String _q(String s) => LabelJob.latin1Safe(s).replaceAll('"', "'").replaceAll(RegExp(r'[\r\n]'), ' ');

  @override
  List<int> nativeLabel(LabelJob job, PrinterProfile p) {
    final b = StringBuffer();
    for (final e in job.elements) {
      switch (e) {
        case LabelText():
          final f = NativeFont.pick(e.heightDots);
          final text = _q(e.text);
          final x = e.centered ? _centeredX(e.x, e.maxWidthDots, text.length * f.charW) : e.x;
          b.write('TEXT $x,${e.y},"${f.id}",0,${f.mult},${f.mult},"$text"\r\n');
        case LabelBar():
          b.write('BAR ${e.x},${e.y},${e.widthDots},${e.heightDots}\r\n');
        case LabelBarcode():
          final kind = e.type == LabelBarcodeType.ean13 ? 'EAN13' : '128';
          b.write('BARCODE ${e.x},${e.y},"$kind",${e.heightDots},${e.humanReadable ? 1 : 0},0,${e.moduleDots},${e.moduleDots * 2},"${_q(e.value)}"\r\n');
      }
    }
    return [..._header(p, job.widthMm, job.heightMm), ...PrintDriver.ascii(b.toString()), ..._print(job.copies)];
  }

  @override
  List<int> probe(PrinterProfile p) => [
        ..._header(p, p.widthMm.clamp(20, 120), p.heightMm == 0 ? 30 : p.heightMm),
        ...PrintDriver.ascii('TEXT 20,20,"3",0,1,1,"TSPL OK"\r\n'),
        ..._print(1),
      ];

  /// GAPDETECT makes the printer feed a short run of labels to measure the gap (BLINE: black mark via AUTODETECT).
  @override
  List<int> calibrate(PrinterProfile p) => PrintDriver.ascii(
      'SIZE ${mmText(p.widthMm)} mm,${mmText(p.heightMm == 0 ? 30 : p.heightMm)} mm\r\n${p.blackMark ? 'BLINE ${mmText(p.gapMm)} mm,0 mm' : 'GAP ${mmText(p.gapMm)} mm,0 mm'}\r\n${p.blackMark ? 'AUTODETECT' : 'GAPDETECT'}\r\n');
}

class ZplDriver extends PrintDriver {
  const ZplDriver();
  @override
  PrinterLanguage get language => PrinterLanguage.zpl;

  String _setup(PrinterProfile p, num wMm, num hMm) =>
      '~SD${p.darkness.clamp(0, 30).toString().padLeft(2, '0')}^XA^PW${_dots(wMm, p.dpi)}^LL${_dots(hMm, p.dpi)}^MN${p.blackMark ? 'M' : 'Y'}^PR${(p.speed + 1).clamp(2, 12)}';

  /// ASCII-hex `^GFA` (1 = black — same as our bitmap).
  @override
  List<int> raster(LogoBitmap source, PrinterProfile p, {int copies = 1}) {
    final b = _oriented(source, p);
    final hex = StringBuffer();
    for (final v in b.bits) {
      hex.write(v.toRadixString(16).padLeft(2, '0').toUpperCase());
    }
    final total = b.bits.length;
    return PrintDriver.ascii('${_setup(p, p.widthMm, p.heightMm == 0 ? 30 : p.heightMm)}^FO0,0^GFA,$total,$total,${b.bytesPerRow},$hex^FS^PQ${copies.clamp(1, 99)}^XZ');
  }

  static String _d(String s) => LabelJob.latin1Safe(s).replaceAll(RegExp(r'[\^~\\\r\n]'), ' ');

  @override
  List<int> nativeLabel(LabelJob job, PrinterProfile p) {
    final b = StringBuffer(_setup(p, job.widthMm, job.heightMm));
    for (final e in job.elements) {
      switch (e) {
        case LabelText():
          final text = _d(e.text);
          final x = e.centered ? _centeredX(e.x, e.maxWidthDots, (text.length * e.heightDots * 0.55).round()) : e.x;
          b.write('^FO$x,${e.y}^A0N,${e.heightDots},${e.heightDots}^FD$text^FS');
        case LabelBar():
          b.write('^FO${e.x},${e.y}^GB${e.widthDots},${e.heightDots},${e.widthDots < e.heightDots ? e.widthDots : e.heightDots}^FS');
        case LabelBarcode():
          final cmd = e.type == LabelBarcodeType.ean13 ? '^BEN,${e.heightDots},${e.humanReadable ? 'Y' : 'N'},N' : '^BCN,${e.heightDots},${e.humanReadable ? 'Y' : 'N'},N,N';
          b.write('^BY${e.moduleDots}^FO${e.x},${e.y}$cmd^FD${_d(e.value)}^FS');
      }
    }
    b.write('^PQ${job.copies.clamp(1, 99)}^XZ');
    return PrintDriver.ascii(b.toString());
  }

  @override
  List<int> probe(PrinterProfile p) => PrintDriver.ascii('^XA^FO20,20^A0N,30,30^FDZPL OK^FS^XZ');

  /// `~JC` = measure media length (a short feed of a few labels).
  @override
  List<int> calibrate(PrinterProfile p) => PrintDriver.ascii('~JC');
}

class CpclDriver extends PrintDriver {
  const CpclDriver();
  @override
  PrinterLanguage get language => PrinterLanguage.cpcl;

  String _open(PrinterProfile p, int hDots, int copies) {
    final res = p.dpi == 300 ? 300 : 200;
    return '! 0 $res $res $hDots ${copies.clamp(1, 99)}\r\nPW ${_dots(p.widthMm, p.dpi)}\r\n${p.darkness > 0 ? 'TONE ${p.darkness.clamp(0, 200)}\r\n' : ''}';
  }

  @override
  List<int> raster(LogoBitmap source, PrinterProfile p, {int copies = 1}) => _cpclRaster(_oriented(source, p), p, copies);

  List<int> _cpclRaster(LogoBitmap b, PrinterProfile p, int copies) => [
        ...PrintDriver.ascii(_open(p, b.height, copies)),
        ...PrintDriver.ascii('EG ${b.bytesPerRow} ${b.height} 0 0 '),
        ...b.bits, // 1 = black, same as our bitmap
        ...PrintDriver.ascii('\r\nFORM\r\nPRINT\r\n'),
      ];

  static String _t(String s) => LabelJob.latin1Safe(s).replaceAll(RegExp(r'[\r\n]'), ' ');

  @override
  List<int> nativeLabel(LabelJob job, PrinterProfile p) {
    final b = StringBuffer(_open(p, _dots(job.heightMm, p.dpi), job.copies));
    for (final e in job.elements) {
      switch (e) {
        case LabelText():
          final text = _t(e.text);
          final f = NativeFont.pick(e.heightDots);
          final x = e.centered ? _centeredX(e.x, e.maxWidthDots, text.length * f.charW) : e.x;
          b.write('TEXT 0 0 $x ${e.y} $text\r\n');
        case LabelBar():
          // CPCL has no filled box: a LINE as thick as the bar is tall (wide bars) or wide (tall bars)
          if (e.widthDots >= e.heightDots) {
            final cy = e.y + e.heightDots ~/ 2;
            b.write('LINE ${e.x} $cy ${e.x + e.widthDots} $cy ${e.heightDots}\r\n');
          } else {
            final cx = e.x + e.widthDots ~/ 2;
            b.write('LINE $cx ${e.y} $cx ${e.y + e.heightDots} ${e.widthDots}\r\n');
          }
        case LabelBarcode():
          b.write('BARCODE-TEXT ${e.humanReadable ? '7 0 5' : 'OFF'}\r\nBARCODE ${e.type == LabelBarcodeType.ean13 ? 'EAN13' : '128'} ${e.moduleDots} 1 ${e.heightDots} ${e.x} ${e.y} ${_t(e.value)}\r\n');
      }
    }
    b.write('FORM\r\nPRINT\r\n');
    return PrintDriver.ascii(b.toString());
  }

  @override
  List<int> probe(PrinterProfile p) => PrintDriver.ascii('! 0 200 200 120 1\r\nTEXT 4 0 20 20 CPCL OK\r\nPRINT\r\n');

  @override
  List<int> calibrate(PrinterProfile p) => const []; // CPCL has no calibration command; use the printer's own feed button
}

class PrintDrivers {
  PrintDrivers._();
  static PrintDriver of(PrinterLanguage l) => switch (l) {
        PrinterLanguage.escpos => const EscPosDriver(),
        PrinterLanguage.tspl => const TsplDriver(),
        PrinterLanguage.zpl => const ZplDriver(),
        PrinterLanguage.cpcl => const CpclDriver(),
      };
}
