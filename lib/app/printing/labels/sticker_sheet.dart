import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:solvexo_pos/app/printing/labels/label_layout.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// A common A4 adhesive-label sheet (Avery-style grids). All numbers are millimetres on an A4 page (210 × 297).
class StickerSheetLayout {
  const StickerSheetLayout({required this.id, required this.name, required this.cols, required this.rows, required this.labelWmm, required this.labelHmm, required this.leftMm, required this.topMm, required this.pitchXmm, required this.pitchYmm});
  final String id, name;
  final int cols, rows;
  final double labelWmm, labelHmm, leftMm, topMm, pitchXmm, pitchYmm;
  int get perSheet => cols * rows;

  /// 65 / 40 / 24 per sheet — the layouts the brief names (the matching Avery L7651 / L7654 / L7159-style grids).
  static const all = <StickerSheetLayout>[
    StickerSheetLayout(id: 'a4-65', name: '65 per sheet (38.1 × 21.2 mm)', cols: 5, rows: 13, labelWmm: 38.1, labelHmm: 21.2, leftMm: 4.7, topMm: 10.7, pitchXmm: 40.6, pitchYmm: 21.2),
    StickerSheetLayout(id: 'a4-40', name: '40 per sheet (45.7 × 25.4 mm)', cols: 4, rows: 10, labelWmm: 45.7, labelHmm: 25.4, leftMm: 9.8, topMm: 21.4, pitchXmm: 48.3, pitchYmm: 25.4),
    StickerSheetLayout(id: 'a4-24', name: '24 per sheet (63.5 × 33.9 mm)', cols: 3, rows: 8, labelWmm: 63.5, labelHmm: 33.9, leftMm: 7.2, topMm: 12.9, pitchXmm: 66.0, pitchYmm: 33.9),
  ];

  static StickerSheetLayout byId(String id) => all.firstWhere((l) => l.id == id, orElse: () => all[1]);

  /// Top-left corner of cell [index] (0-based, row by row) on the page.
  /// [dx]/[dy] = this device's printer calibration (see [SheetCalibration]) added to every cell.
  (double x, double y) cell(int index, {double dx = 0, double dy = 0}) => (leftMm + (index % cols) * pitchXmm + dx, topMm + (index ~/ cols) * pitchYmm + dy);
}

/// Which cell each label lands in: [startIndex] (0-based) skips the cells already used on a half-used sheet; the flat [labels] list continues
/// onto new sheets. Returns one list per page of (cellIndex → label index).
List<List<(int cell, int label)>> planSheets(StickerSheetLayout l, int labelCount, {int startIndex = 0}) {
  final start = startIndex.clamp(0, l.perSheet - 1);
  final pages = <List<(int, int)>>[];
  var cell = start;
  var page = <(int, int)>[];
  for (var i = 0; i < labelCount; i++) {
    if (cell >= l.perSheet) {
      pages.add(page);
      page = [];
      cell = 0;
    }
    page.add((cell, i));
    cell++;
  }
  if (page.isNotEmpty) pages.add(page);
  return pages;
}

/// The A4 sticker-sheet PDF: every copy of every item (the same label design the printer would print) in the sheet's cells, starting at
/// [startIndex] so a half-used sheet is not wasted. The sheet's cell size replaces the template's size; the design is laid out for that cell.
class StickerSheetPdf {
  StickerSheetPdf._();
  static const _dpi = 300;

  static Future<Uint8List> build({
    required StickerSheetLayout layout,
    required LabelTemplate template,
    required List<LabelItem> items,
    required String currency,
    required int exponent,
    String storeName = '',
    int startIndex = 0,
    double offsetXmm = 0,
    double offsetYmm = 0,
  }) async {
    // one picture per ITEM (copies reuse it): a 500-label batch of 20 items renders 20 bitmaps, not 500
    final png = <int, pw.MemoryImage>{};
    final flat = <int>[]; // item index per label
    for (var k = 0; k < items.length; k++) {
      for (var c = 0; c < items[k].qty; c++) {
        flat.add(k);
      }
    }
    for (var k = 0; k < items.length; k++) {
      final job = LabelLayout.build(template, items[k], dpi: _dpi, currency: currency, exponent: exponent, storeName: storeName, widthMm: layout.labelWmm.round().toDouble(), heightMm: layout.labelHmm.round().toDouble());
      final bmp = await PrintRasterizer.label(job, dpi: _dpi);
      png[k] = pw.MemoryImage(await PrintRasterizer.png(bmp));
    }
    final doc = pw.Document();
    for (final page in planSheets(layout, flat.length, startIndex: startIndex)) {
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(children: [
          for (final (cell, label) in page)
            pw.Positioned(
              left: layout.cell(cell, dx: offsetXmm, dy: offsetYmm).$1 * PdfPageFormat.mm,
              top: layout.cell(cell, dx: offsetXmm, dy: offsetYmm).$2 * PdfPageFormat.mm,
              child: pw.SizedBox(width: layout.labelWmm * PdfPageFormat.mm, height: layout.labelHmm * PdfPageFormat.mm, child: pw.Image(png[flat[label]]!, fit: pw.BoxFit.fill)),
            ),
        ]),
      ));
    }
    return doc.save();
  }
}

/// Printers rarely print an A4 page exactly where the file says: this device's shift for one sheet layout, in millimetres (±5 mm in 0.5 mm
/// steps). Saved per layout on this device; the same shift applies to the label sheet and to the alignment test page.
class SheetCalibration {
  const SheetCalibration(this.xMm, this.yMm);
  final double xMm, yMm;
  static const zero = SheetCalibration(0, 0);
  static const maxMm = 5.0, stepMm = 0.5;
  static const key = 'pos_sheet_calibration_v1';

  static double snap(double v) => ((v.clamp(-maxMm, maxMm)) / stepMm).round() * stepMm;
  SheetCalibration copyWith({double? xMm, double? yMm}) => SheetCalibration(snap(xMm ?? this.xMm), snap(yMm ?? this.yMm));
  bool get isZero => xMm == 0 && yMm == 0;

  static Future<Map<String, dynamic>> _all() async {
    try {
      final d = jsonDecode(await AppPreferences.getString(key) ?? '{}');
      return d is Map ? d.cast<String, dynamic>() : {};
    } catch (_) {
      return {};
    }
  }

  static Future<SheetCalibration> load(String layoutId) async {
    final v = (await _all())[layoutId];
    if (v is List && v.length == 2 && v[0] is num && v[1] is num) return SheetCalibration(snap((v[0] as num).toDouble()), snap((v[1] as num).toDouble()));
    return zero;
  }

  static Future<void> save(String layoutId, SheetCalibration c) async {
    final all = await _all();
    all[layoutId] = [c.xMm, c.yMm];
    await AppPreferences.setString(key, jsonEncode(all));
  }
}

/// "Print alignment test": one A4 page with only the OUTLINES of every cell with this device's calibration applied.
/// Held against a real sheet to the light, the outlines must sit on the sticker edges; if not, the owner nudges X/Y and prints again.
class StickerSheetAlignment {
  StickerSheetAlignment._();

  static Future<Uint8List> build(StickerSheetLayout layout, {double offsetXmm = 0, double offsetYmm = 0}) async {
    final doc = pw.Document();
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Stack(children: [
        for (var i = 0; i < layout.perSheet; i++)
          pw.Positioned(
            left: layout.cell(i, dx: offsetXmm, dy: offsetYmm).$1 * PdfPageFormat.mm,
            top: layout.cell(i, dx: offsetXmm, dy: offsetYmm).$2 * PdfPageFormat.mm,
            child: pw.Container(
              width: layout.labelWmm * PdfPageFormat.mm,
              height: layout.labelHmm * PdfPageFormat.mm,
              decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.4)),
            ),
          ),
      ]),
    ));
    return doc.save();
  }
}
