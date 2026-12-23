import 'package:flutter/painting.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart' show PosAlign;
import 'package:solvexo_pos/app/l10n/app_translations.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';
import 'package:solvexo_pos/utils/receipt_logo.dart';
import 'package:solvexo_pos/utils/tax_document_escpos.dart';

/// Receipt-shaped jobs as [RasterLine]s, for raster mode (Urdu / any script the printer's code page can't print). The native ESC/POS
/// builders are untouched; this mirrors their content and order so the two outputs say the same thing.
class DocRaster {
  DocRaster._();

  static double _size(int widthDots) => widthDots <= 400 ? 22 : 26;

  static TextAlign _align(PosAlign a) => switch (a) { PosAlign.center => TextAlign.center, PosAlign.right => TextAlign.right, _ => TextAlign.left };

  static List<RasterLine> fromDocLines(List<DocLine> lines, {required int widthDots}) {
    final s = _size(widthDots);
    return [
      for (final l in lines)
        if (l.isRule)
          const RasterLine.rule()
        else if (l.isBlank)
          RasterLine('', size: s * 0.6)
        else if (l.isQr)
          RasterLine.qr(l.text)
        else
          RasterLine(l.text, size: l.big ? s * 1.6 : s, bold: l.bold || l.big, align: _align(l.align)),
    ];
  }

  /// The receipt as raster lines: the SAME content in the SAME order as `ReceiptEscPosBuilder.build` (logo, banners, header block, items, totals,
  /// payments, points, fiscal block with its logo + QR, footer, receipt QR, receipt-number Code 128). Rows put the label left and the amount flush
  /// right with each cell choosing its own text direction, so Urdu names and customers print correctly. [paperMm] is 58 or 80.
  static List<RasterLine> receipt(ReceiptData d, {required int paperMm, ReceiptLabels labels = ReceiptLabels.english}) {
    final wide = paperMm > 58;
    final s = wide ? 26.0 : 22.0;
    final qrPx = wide ? 5 : 4;
    final out = <RasterLine>[];
    void center(String t, {bool bold = false}) => out.add(RasterLine(t, size: s, bold: bold, align: TextAlign.center));
    void big(String t) => out.add(RasterLine(t, size: s * 1.7, bold: true, align: TextAlign.center));
    void rule() => out.add(const RasterLine.rule());
    void row(String l, String v, {bool bold = false}) => out.add(RasterLine.row(l, v, size: s, bold: bold));
    void blank() => out.add(RasterLine.gap(s));

    final logo = d.logoUrl == null ? null : ReceiptLogoStore.cached(d.logoUrl, paperMm);
    if (logo != null) out.add(RasterLine.image(logo));
    if (d.banner != null) big('*** ${d.banner} ***');
    if (d.offlineNote != null) center('*** ${d.offlineNote} ***', bold: true);
    if (d.reprintNumber != null) {
      center('REPRINT #${d.reprintNumber}', bold: true);
    } else if (d.isCopy) {
      center('COPY', bold: true);
    }
    if (d.businessName != null) big(d.businessName!);
    if (d.header != null) center(d.header!);
    if (d.address != null) center(d.address!);
    if (d.taxId != null) center(d.taxId!);
    center('${labels.receipt} ${d.receiptNumber}', bold: true);
    if (d.offlineRef != null) center(receiptRefLine(d.offlineRef!));
    center(d.dateText);
    if (d.cashier != null) center('${labels.cashier}: ${d.cashier}');
    rule();
    for (final l in d.lines) {
      row(l.name, l.total);
      out.add(RasterLine('  ${l.qtyAndPrice}${l.note != null ? '  (${l.note})' : ''}', size: s));
    }
    rule();
    row(labels.subtotal, d.subtotal);
    if (d.discount != null) row(d.discountLabel ?? labels.discount, d.discount!);
    if (d.tax != null) row(d.taxLabel ?? labels.tax, d.tax!);
    blank();
    row(labels.total, d.total, bold: true);
    blank();
    for (final p in d.payments) {
      row(p.label, p.amount);
      if (p.detail != null) out.add(RasterLine('  ${p.detail}', size: s));
    }
    if (d.change != null) row(labels.change, d.change!);
    for (final r in d.refunds) {
      row(r.label, r.amount);
    }
    if (d.customer != null) row(labels.customer, d.customer!);
    if (d.pointsEarned != null) row(labels.pointsEarned, '${d.pointsEarned}');
    if (d.pointsRedeemed != null) row(labels.pointsRedeemed, '${d.pointsRedeemed}');
    if (d.pointsBalance != null) row(labels.pointsBalance, '${d.pointsBalance}');
    final fp = d.fiscalPrint;
    if (!fp.isEmpty) {
      rule();
      for (final l in fp.lines) {
        if (l.label.isNotEmpty) center(l.label);
        center(l.value, bold: true);
      }
      final fl = fp.logoUrl == null ? null : ReceiptLogoStore.cached(fp.logoUrl, paperMm);
      if (fl != null) out.add(RasterLine.image(fl));
      if (fp.qr != null) out.add(RasterLine.qr(fp.qr!, modulePx: qrPx));
    }
    if (labels.thanks.isNotEmpty) {
      rule();
      center(labels.thanks, bold: true);
    }
    if (d.footer != null) {
      rule();
      center(d.footer!);
    }
    if (d.qrPayload != null) {
      blank();
      out.add(RasterLine.qr(d.qrPayload!, modulePx: qrPx));
    }
    if (d.barcodeData != null) {
      blank();
      out.add(RasterLine.barcode(d.barcodeData!, modulePx: wide ? 2 : 1, barHeight: 60));
    }
    return out;
  }
}
