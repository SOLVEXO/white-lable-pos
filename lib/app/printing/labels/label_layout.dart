import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/native_font.dart';
import 'package:solvexo_pos/app/printing/raster/barcode_encoder.dart';
import 'package:solvexo_pos/utils/money.dart';

/// Which code a label prints and how: the item's OWN barcode as the template's type (EAN-13 only when the digits really are a valid EAN-13,
/// otherwise Code 128). A label never carries a code the till cannot find: there is NO SKU fallback (the catalogue lookup matches barcodes
/// only), and a barcode with characters a printer cannot draw is not printed altered. [value] null = nothing scannable to print.
class ResolvedBarcode {
  const ResolvedBarcode(this.value, this.type);
  final String? value;
  final LabelBarcodeType type;
}

String _ascii(String s) => s.runes.where((r) => r >= 32 && r <= 126).map(String.fromCharCode).join();

ResolvedBarcode resolveBarcode(LabelTemplate t, LabelItem i) {
  final b = i.barcode.trim();
  if (b.isEmpty) return const ResolvedBarcode(null, LabelBarcodeType.code128);
  if (t.barcodeType == LabelBarcodeType.ean13 && BarcodeEncoder.isValidEan13(b)) return ResolvedBarcode(b, LabelBarcodeType.ean13);
  if (_ascii(b) != b) return const ResolvedBarcode(null, LabelBarcodeType.code128); // would print a different code than the one stored
  return ResolvedBarcode(b, LabelBarcodeType.code128);
}

/// The ONE place a label is laid out. Pure: the same template + item + dpi always gives the same dots, so the preview, the native TSPL/ZPL/CPCL
/// commands, the raster print and the A4 sticker sheet all show the same label. Everything is positioned in DOTS from the top-left corner.
///
/// Top to bottom: store name · product name (bold) · variant · price (bold) · SKU / lot / expiry line · barcode with its digits below.
/// The barcode always gets at least [minBarcodeMm]: when the label is too small for every row, the optional rows are dropped (SKU/lot/expiry
/// line first, then store name, then the variant) — never the name, the price or the barcode.
class LabelLayout {
  LabelLayout._();
  static const minBarcodeMm = 5.0;

  /// The inner margin of every label design (mm from the sticker edge), on ALL four edges: nothing is drawn in the last 1.5 mm. Real printers
  /// drift ±1 mm and the DT-150LP cut the barcode digits at the bottom edge with 0.5 mm.
  static const minMarginMm = 1.5;

  /// Height reserved under the bars for the human-readable digits (the raster draws them 18 dots tall + 2 dots below the bars; the native font 7 is similar).
  static const digitsMm = 2.8;

  static int dots(double mm, int dpi) => (mm * dpi / 25.4).round();

  static String priceText(LabelItem i, {required String currency, required int exponent}) =>
      Money.format((i.priceMinor ?? 0) / _pow10(exponent), currency: currency, exponent: exponent);

  static num _pow10(int e) {
    var r = 1;
    for (var k = 0; k < e; k++) {
      r *= 10;
    }
    return r;
  }

  static String _expiry(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Cuts [s] to what fits [maxW] dots at [h] dots tall. Native: the printer's own fixed-pitch font cell decides (it cannot ellipsise or
  /// shrink), so the cut is exactly where the printer stops; raster: a proportional-font estimate (the rasterizer ellipsises the rest).
  static String _fit(String s, int h, int maxW, bool native) {
    final n = native ? NativeFont.pick(h).charsIn(maxW) : (maxW / (h * 0.52)).floor();
    return s.length <= n || n < 2 ? s : s.substring(0, n);
  }

  /// null = the design fits a [wMm] × [hMm] label; otherwise what does not fit, in words (the size picker shows it as a warning). Checks a sample
  /// item: the barcode must stay inside the label, keep bars thick enough to scan and its minimum height, and no row the template asks for may be
  /// dropped to make room.
  static String? fitProblem(LabelTemplate t, double wMm, double hMm, {int dpi = 203}) {
    const sample = LabelItem(name: 'Sample product', variant: 'Red', priceMinor: 12500, barcode: '2000000000015');
    final j = build(t, sample, dpi: dpi, currency: '', exponent: 2, storeName: 'Store', widthMm: wMm, heightMm: hMm);
    final w = dots(wMm, dpi), h = dots(hMm, dpi);
    final bc = j.elements.whereType<LabelBarcode>().firstOrNull;
    if (bc != null) {
      final modules = bc.type == LabelBarcodeType.ean13 ? 95 : 110;
      if (bc.x + modules * bc.moduleDots > w) return 'Too narrow: the barcode would run past the edge of the label.';
      if (bc.moduleDots < 2 && dpi <= 203) return 'Too narrow for a reliable barcode: the bars would be very thin and may not scan.';
      if (bc.heightDots < dots(minBarcodeMm, dpi) - 1) return 'Too short: the barcode would be under ${mmTextShort(minBarcodeMm)} mm tall and may not scan.';
      if (bc.y + bc.heightDots + dots(digitsMm, dpi) > h - dots(minMarginMm, dpi)) return 'Too short: the barcode and its digits would run past the bottom of the label.';
    }
    final wanted = 1 + (t.showStoreName ? 1 : 0) + (t.showVariant ? 1 : 0) + (t.showPrice ? 1 : 0);
    if (j.elements.whereType<LabelText>().length < wanted) return 'Not everything fits: some rows (store name or variant) are left out to keep the barcode readable.';
    return null;
  }

  static String mmTextShort(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';

  /// [widthMm]/[heightMm] override the template's size (the A4 sheet lays the same design into its own cell size). [native] = the printer
  /// draws the text with its own fixed-pitch font, so long text is cut a little earlier than in the raster.
  static LabelJob build(LabelTemplate t, LabelItem item, {required int dpi, required String currency, required int exponent, String storeName = '', double? widthMm, double? heightMm, int copies = 1, bool native = false}) {
    final double wMm = widthMm ?? t.widthMm.toDouble();
    final double hMm = heightMm ?? t.heightMm.toDouble();
    final w = dots(wMm, dpi);
    final h = dots(hMm, dpi);
    final m = dots(minMarginMm, dpi).clamp(8, 40); // 1.5 mm on every edge: printers drift ±0.5–1 mm and anything in the last millimetre gets cut
    final avail = w - 2 * m;
    final gap = dots(0.5, dpi).clamp(2, 12);
    final fName = dots(3.2, dpi);
    final fSmall = dots(2.3, dpi);
    final fPrice = dots(4.2, dpi);

    // the optional rows, in the order they are dropped (last first)
    final extra = <String>[
      if (t.showSku && item.sku.trim().isNotEmpty) 'SKU ${item.sku.trim()}',
      if (t.showLot && item.lot.trim().isNotEmpty) 'Lot ${item.lot.trim()}',
      if (t.showExpiry && item.expiry != null) 'Exp ${_expiry(item.expiry!)}',
    ].join('   ');
    var showExtra = extra.isNotEmpty;
    var showStore = t.showStoreName && storeName.trim().isNotEmpty;
    var showVariant = t.showVariant && item.variant.trim().isNotEmpty;
    final showPrice = t.showPrice && item.priceMinor != null;
    final bc = resolveBarcode(t, item);
    final hr = dots(digitsMm, dpi); // the digits under the bars
    final minBar = dots(minBarcodeMm, dpi);

    int textHeight() =>
        (showStore ? fSmall + gap : 0) + (fName + gap) + (showVariant ? fSmall + gap : 0) + (showPrice ? fPrice + gap : 0) + (showExtra ? fSmall + gap : 0);
    int barSpace() => h - 2 * m - textHeight() - (bc.value == null ? 0 : hr + gap);
    for (final drop in [() => showExtra = false, () => showStore = false, () => showVariant = false]) {
      if (bc.value == null || barSpace() >= minBar) break;
      drop();
    }

    final els = <LabelElement>[];
    var y = m;
    if (showStore) {
      els.add(LabelText(m, y, _fit(storeName.trim(), fSmall, avail, native), heightDots: fSmall, maxWidthDots: avail));
      y += fSmall + gap;
    }
    els.add(LabelText(m, y, _fit(item.name.trim(), fName, avail, native), heightDots: fName, bold: true, maxWidthDots: avail));
    y += fName + gap;
    if (showVariant) {
      els.add(LabelText(m, y, _fit(item.variant.trim(), fSmall, avail, native), heightDots: fSmall, maxWidthDots: avail));
      y += fSmall + gap;
    }
    if (showPrice) {
      els.add(LabelText(m, y, priceText(item, currency: currency, exponent: exponent), heightDots: fPrice, bold: true, maxWidthDots: avail));
      y += fPrice + gap;
    }
    if (showExtra) {
      els.add(LabelText(m, y, _fit(extra, fSmall, avail, native), heightDots: fSmall, maxWidthDots: avail));
      y += fSmall + gap;
    }
    if (bc.value != null) {
      final modules = bc.type == LabelBarcodeType.ean13 ? 95 : BarcodeEncoder.code128(bc.value!).length;
      final mod = (avail ~/ modules).clamp(1, 4);
      final barH = (h - m - hr - gap - y).clamp(dots(4, dpi), dots(18, dpi));
      final x = m + ((avail - modules * mod) ~/ 2).clamp(0, avail);
      els.add(LabelBarcode(x, y, bc.value!, type: bc.type, heightDots: barH, moduleDots: mod));
    }
    return LabelJob(widthMm: wMm, heightMm: hMm, elements: els, copies: copies);
  }
}
