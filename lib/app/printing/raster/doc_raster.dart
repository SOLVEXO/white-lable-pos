import 'package:flutter/painting.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart' show PosAlign;
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';
import 'package:solvexo_pos/utils/receipt_escpos_builder.dart';
import 'package:solvexo_pos/utils/tax_document_escpos.dart';

/// Receipt-shaped jobs as [RasterLine]s, for raster mode (Urdu / any script the printer's code page can't print). The native ESC/POS
/// builders are untouched; this mirrors their content so the two outputs say the same thing. Not rasterised yet: the store logo and the
/// receipt-number barcode (the number is printed as text).
class DocRaster {
  DocRaster._();

  static double _size(int widthDots) => widthDots <= 400 ? 22 : 26;

  static TextAlign _align(PosAlign a) => switch (a) { PosAlign.center => TextAlign.center, PosAlign.right => TextAlign.right, _ => TextAlign.left };

  static List<RasterLine> fromDocLines(List<DocLine> lines, {required int widthDots}) {
    final s = _size(widthDots);
    return [
      for (final l in lines)
        if (l.isRule)
          RasterLine('─' * (widthDots ~/ (s * 0.62)), size: s, mono: true)
        else if (l.isBlank)
          RasterLine('', size: s * 0.6)
        else if (l.isQr)
          RasterLine.qr(l.text)
        else
          RasterLine(l.text, size: l.big ? s * 1.6 : s, bold: l.bold || l.big, align: _align(l.align)),
    ];
  }

  /// Two-column rows are laid out by the text engine (label left, value right) using a tab-free trick: one line with a wide gap is not
  /// reliable for RTL, so rows are emitted as `label` + right-aligned `value` lines only when they don't fit together.
  static List<RasterLine> receipt(ReceiptData d, {required int widthDots}) {
    final s = _size(widthDots);
    final cols = (widthDots / (s * 0.62)).floor();
    final out = <RasterLine>[];
    void center(String t, {bool bold = false}) => out.add(RasterLine(t, size: s, bold: bold, align: TextAlign.center));
    void rule() => out.add(RasterLine('─' * cols, size: s, mono: true));
    void row(String l, String v, {bool bold = false}) {
      for (final x in ReceiptEscPosBuilder.twoColumn(l, v, cols)) {
        out.add(RasterLine(x, size: s, bold: bold, mono: true));
      }
    }

    if (d.banner != null) out.add(RasterLine('*** ${d.banner} ***', size: s * 1.5, bold: true, align: TextAlign.center));
    if (d.offlineNote != null) center('*** ${d.offlineNote} ***', bold: true);
    if (d.reprintNumber != null) {
      center('REPRINT #${d.reprintNumber}', bold: true);
    } else if (d.isCopy) {
      center('COPY', bold: true);
    }
    if (d.businessName != null) out.add(RasterLine(d.businessName!, size: s * 1.5, bold: true, align: TextAlign.center));
    if (d.header != null) center(d.header!);
    if (d.address != null) center(d.address!);
    if (d.taxId != null) center(d.taxId!);
    center('Receipt ${d.receiptNumber}', bold: true);
    if (d.offlineRef != null) center('Offline ref ${d.offlineRef}');
    center(d.dateText);
    if (d.cashier != null) center('Cashier: ${d.cashier}');
    rule();
    for (final l in d.lines) {
      row(l.name, l.total);
      out.add(RasterLine('  ${l.qtyAndPrice}${l.note != null ? '  (${l.note})' : ''}', size: s));
    }
    rule();
    row('Subtotal', d.subtotal);
    if (d.discount != null) row(d.discountLabel ?? 'Discount', d.discount!);
    if (d.tax != null) row(d.taxLabel ?? 'Tax', d.tax!);
    row('TOTAL', d.total, bold: true);
    for (final p in d.payments) {
      row(p.label, p.amount);
      if (p.detail != null) out.add(RasterLine('  ${p.detail}', size: s));
    }
    if (d.change != null) row('Change', d.change!);
    for (final r in d.refunds) {
      row(r.label, r.amount);
    }
    if (d.customer != null) row('Customer', d.customer!);
    if (d.pointsEarned != null) row('Points earned', '${d.pointsEarned}');
    if (d.pointsRedeemed != null) row('Points redeemed', '${d.pointsRedeemed}');
    if (d.pointsBalance != null) row('Points balance', '${d.pointsBalance}');
    final fp = d.fiscalPrint;
    if (!fp.isEmpty) {
      rule();
      for (final l in fp.lines) {
        if (l.label.isNotEmpty) center(l.label);
        center(l.value, bold: true);
      }
      if (fp.qr != null) out.add(RasterLine.qr(fp.qr!));
    }
    if (d.footer != null) {
      rule();
      center(d.footer!);
    }
    if (d.qrPayload != null) out.add(RasterLine.qr(d.qrPayload!));
    if (d.barcodeData != null) center(d.barcodeData!);
    return out;
  }
}
