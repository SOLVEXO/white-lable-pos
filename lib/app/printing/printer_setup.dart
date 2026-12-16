import 'package:solvexo_pos/app/printing/drivers/print_driver.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/utils/receipt_escpos_builder.dart';
import 'package:flutter/painting.dart' show TextAlign;
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart' show PaperSize;

/// The jobs the add-printer wizard sends: test page / test label, language probes and calibration. Everything goes through the same
/// [PrintDispatcher] as real printing, so what the wizard proves is what a sale will do.
class PrinterSetup {
  PrinterSetup(this.dispatcher);
  final PrintDispatcher dispatcher;

  /// Probe order for "Auto-detect language". Each probe prints ONE short slip/label; the user confirms which one came out readable.
  /// Label printers try their own languages first; a receipt printer tries ESC/POS first.
  static List<PrinterLanguage> probeOrder(PrinterRole role) => role == PrinterRole.label
      ? const [PrinterLanguage.tspl, PrinterLanguage.zpl, PrinterLanguage.cpcl, PrinterLanguage.escpos]
      : const [PrinterLanguage.escpos, PrinterLanguage.tspl, PrinterLanguage.zpl, PrinterLanguage.cpcl];

  /// What a printer in that language prints for the probe, in words (shown to the user to confirm).
  static String probeText(PrinterLanguage l) => switch (l) {
        PrinterLanguage.escpos => 'ESC/POS OK',
        PrinterLanguage.tspl => 'TSPL OK',
        PrinterLanguage.zpl => 'ZPL OK',
        PrinterLanguage.cpcl => 'CPCL OK',
      };

  Future<PrintResult> sendProbe(PrinterProfile p, PrinterLanguage language) =>
      dispatcher.send(p, PrintDrivers.of(language).probe(p.copyWith(language: language)));

  /// Label calibration (TSPL GAPDETECT / ZPL ~JC). A printer language without it reports that plainly.
  Future<PrintResult> calibrate(PrinterProfile p) async {
    final bytes = PrintDrivers.of(p.language).calibrate(p);
    if (bytes.isEmpty) return const PrintResult.failed('This printer language has no calibration command. Use the printer\'s own feed/calibrate button.', fallbacks: []);
    return dispatcher.send(p, bytes);
  }

  /// "2x1 in" for the 2″ × 1″ stock, otherwise "W x H mm".
  static String sizeName(double wMm, double hMm) => (wMm - 50.8).abs() < 0.05 && (hMm - 25.4).abs() < 0.05 ? '2x1 in' : '${mmText(wMm)}x${mmText(hMm)} mm';

  /// The test / alignment label: a border 1 mm inside the label edge (so a label printed too high, low, left or right shows at once which
  /// side is cut), a cross in the centre, the label size centred as text, and a sample EAN-13 with its digits (a fixed GS1 in-store sample with
  /// a valid check digit). Everything is placed from the label's own size, so it fits any stock and stays inside the edge.
  static LabelJob testLabel(PrinterProfile p) {
    final wMm = p.widthMm, hMm = p.heightMm == 0 ? 30.0 : p.heightMm;
    int d(double mm) => (mm * p.dpi / 25.4).round();
    final w = d(wMm), h = d(hMm);
    final inset = d(1), t = d(0.25).clamp(2, 6);
    final cx = w ~/ 2, cy = h ~/ 2, arm = d(3);
    final textH = d(2.8), textY = inset + t + d(1);
    const digits = 20; // the human-readable line under the bars
    final barY = cy + arm + d(0.6);
    final barH = (h - inset - t - digits - d(0.6) - barY).clamp(d(3), d(12));
    final mod = w >= 95 * 2 + 2 * (inset + t) ? 2 : 1;
    return LabelJob(widthMm: wMm, heightMm: hMm, copies: 1, elements: [
      LabelBar(inset, inset, w - 2 * inset, t), // top
      LabelBar(inset, h - inset - t, w - 2 * inset, t), // bottom
      LabelBar(inset, inset, t, h - 2 * inset), // left
      LabelBar(w - inset - t, inset, t, h - 2 * inset), // right
      LabelBar(cx - arm, cy - t ~/ 2, 2 * arm, t), // cross, horizontal
      LabelBar(cx - t ~/ 2, cy - arm, t, 2 * arm), // cross, vertical
      LabelText(inset + t, textY, 'Solvexo ${sizeName(wMm, hMm)}', heightDots: textH, bold: true, maxWidthDots: w - 2 * (inset + t), centered: true),
      LabelBarcode((w - 95 * mod) ~/ 2, barY, '2000000000015', type: LabelBarcodeType.ean13, heightDots: barH, moduleDots: mod),
    ]);
  }

  /// The profile as the ruler uses it: the label is the FULL head width, no offsets, image mode, so whatever of the sticker sits under the head
  /// shows which head positions it covers (independent of REFERENCE/SHIFT support).
  static PrinterProfile rulerProfile(PrinterProfile p) => p.copyWith(widthMm: p.headWidthMm, heightMm: 25.4, offsetXmm: 0, offsetYmm: 0, mode: PrintMode.raster);

  /// The measuring ruler: a tick every 1 mm (longer every 5 mm and 10 mm) across the whole head with the mm number every 5 mm (0, 5, 10 …) on top
  /// and a second row of numbers half a step later (2½, 7½ …) at the bottom, so a 50 mm sticker still shows several readable numbers.
  static LabelJob rulerLabel(PrinterProfile p) {
    final hMm = 25.4;
    int d(double mm) => (mm * p.dpi / 25.4).round();
    final w = d(p.headWidthMm), h = d(hMm);
    final t = d(0.25).clamp(2, 4);
    final els = <LabelElement>[];
    final fh = d(2.1); // number height
    final nameH = d(2.6);
    for (var mm = 0; mm <= p.headWidthMm.floor(); mm++) {
      final x = d(mm.toDouble());
      final len = d(mm % 10 == 0 ? 5 : mm % 5 == 0 ? 4 : 2);
      if (x + t > w) break;
      els.add(LabelBar(x, 0, t, len)); // top ticks, hanging down
    }
    for (var mm = 0; mm <= p.headWidthMm.floor(); mm++) {
      final x = d(mm.toDouble());
      if (x + t > w) break;
      final len = d(mm % 10 == 0 ? 5 : mm % 5 == 0 ? 4 : 2);
      els.add(LabelBar(x, h - len, t, len)); // bottom ticks, standing up
    }
    for (var mm = 0; mm <= p.headWidthMm.floor(); mm += 5) {
      final x = d(mm.toDouble()) + t ~/ 2;
      els.add(LabelText((x - d(2.5)).clamp(0, w - d(5)), d(5.6), '$mm', heightDots: fh, bold: true, maxWidthDots: d(5), centered: true));
    }
    for (var mm = 2.5; mm <= p.headWidthMm - 2.5; mm += 5) {
      final x = d(mm) + t ~/ 2;
      els.add(LabelBar(x, h - d(4), t, d(4))); // a tick under each half-step number
      final txt = '${mm.floor()}½';
      els.add(LabelText((x - d(3)).clamp(0, w - d(6)), h - d(4) - fh - d(0.8), txt, heightDots: fh, maxWidthDots: d(6), centered: true));
    }
    els.add(LabelText(d(8), (h - nameH) ~/ 2, 'Solvexo ruler · head ${mmText(p.headWidthMm)} mm · 1 tick = 1 mm', heightDots: nameH, maxWidthDots: w - d(16), centered: true));
    return LabelJob(widthMm: p.headWidthMm, heightMm: hMm, elements: els);
  }

  static Future<List<int>> encodeRuler(PrinterProfile p) async {
    final rp = rulerProfile(p);
    final job = rulerLabel(rp);
    return PrintDrivers.of(rp.language).encodeLabel(job, rp, bitmap: await PrintRasterizer.label(job, dpi: rp.dpi));
  }

  /// Prints ONE ruler label on a label printer (setup aid: where does the stock sit under the head?).
  Future<PrintResult> printRuler(PrinterProfile p) => dispatcher.sendWith(p, () => encodeRuler(p));

  Future<List<int>> encodeTestLabel(PrinterProfile p) async {
    final placed = p.place(testLabel(p));
    final job = placed.job;
    final driver = PrintDrivers.of(p.language);
    final needRaster = !driver.supportsNativeLabels || job.rasterOn(p);
    return driver.encodeLabel(job, placed.profile, bitmap: needRaster ? await PrintRasterizer.label(job, dpi: p.dpi) : null);
  }

  /// The profile's test: receipt/kitchen → a short receipt-style page; label → the test label.
  Future<PrintResult> testPrint(PrinterProfile p) => dispatcher.sendWith(p, () async {
        if (p.isLabel) return encodeTestLabel(p);
        if (p.mode == PrintMode.raster || p.language != PrinterLanguage.escpos) {
          final dots = p.widthMm <= 58 ? 384 : 576;
          final bmp = await PrintRasterizer.lines(const [
            RasterLine('Solvexo POS', size: 40, bold: true, align: TextAlign.center),
            RasterLine('Test print', align: TextAlign.center),
            RasterLine('اردو ٹیسٹ — Urdu test', align: TextAlign.center),
          ], widthDots: dots);
          return PrintDrivers.of(p.language).raster(bmp, p);
        }
        return ReceiptEscPosBuilder.buildTest(paperSize: p.widthMm <= 58 ? PaperSize.mm58 : PaperSize.mm80, openDrawer: false);
      });
}
