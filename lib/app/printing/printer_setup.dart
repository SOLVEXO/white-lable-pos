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

  /// A test label that shows the size, the edges and a barcode: size line and an EAN-13 (a fixed GS1 in-store sample with a valid check digit).
  static LabelJob testLabel(PrinterProfile p) {
    final w = p.widthMm, h = p.heightMm == 0 ? 30 : p.heightMm;
    return LabelJob(widthMm: w, heightMm: h, copies: 1, elements: [
      const LabelText(8, 6, 'Solvexo test label', heightDots: 24, bold: true),
      LabelText(8, 36, '$w x $h mm  ${p.dpi} dpi', heightDots: 20),
      const LabelBarcode(8, 64, '2000000000015', type: LabelBarcodeType.ean13, heightDots: 56, moduleDots: 2),
    ]);
  }

  Future<List<int>> encodeTestLabel(PrinterProfile p) async {
    final job = testLabel(p);
    final driver = PrintDrivers.of(p.language);
    final needRaster = !driver.supportsNativeLabels || job.rasterOn(p);
    return driver.encodeLabel(job, p, bitmap: needRaster ? await PrintRasterizer.label(job, dpi: p.dpi) : null);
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
