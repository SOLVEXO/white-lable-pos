import 'dart:typed_data';

import 'package:solvexo_pos/app/printing/drivers/print_driver.dart';
import 'package:solvexo_pos/app/printing/labels/label_layout.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/labels/sticker_sheet.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';

/// How a batch ended. [sent] counts LABELS (not jobs) that the printer accepted.
class LabelRunResult {
  const LabelRunResult({required this.sent, required this.total, this.error, this.cancelled = false});
  final int sent, total;
  final String? error;
  final bool cancelled;
  bool get ok => error == null && !cancelled && sent == total;
}

/// Prints label batches: one safe-sized job at a time (so a 500-label run never builds one giant buffer or hangs the printer), progress after
/// every job, and a cancel that stops BEFORE the next job. The label is encoded per job — native TSPL / ZPL / CPCL commands, or the raster
/// bitmap when the profile is raster or the text needs it — exactly like the test label. Never throws.
class LabelPrintService {
  LabelPrintService({required this.dispatcher, this.maxCopiesPerJob = 50});
  final PrintDispatcher dispatcher;

  /// A job never asks the printer for more copies than this (printer buffers and timeouts differ; 50 is safe on the common models).
  final int maxCopiesPerJob;

  /// The jobs for [items]: each item's quantity split into chunks of at most [maxCopiesPerJob] copies, in item order.
  List<LabelJob> jobs(LabelTemplate t, List<LabelItem> items, {required PrinterProfile profile, required String currency, required int exponent, String storeName = ''}) {
    final out = <LabelJob>[];
    for (final it in items) {
      var left = it.qty;
      while (left > 0) {
        final n = left > maxCopiesPerJob ? maxCopiesPerJob : left;
        // the profile's label size wins when the printer's stock differs from the design (the roll in the printer is what it is)
        out.add(LabelLayout.build(t, it, dpi: profile.dpi, currency: currency, exponent: exponent, storeName: storeName, widthMm: profile.widthMm > 0 ? profile.widthMm : null, heightMm: profile.heightMm > 0 ? profile.heightMm : null, copies: n, native: profile.mode == PrintMode.native));
        left -= n;
      }
    }
    return out;
  }

  static int totalLabels(List<LabelItem> items) => items.fold(0, (a, i) => a + i.qty);

  Future<List<int>> encode(LabelJob design, PrinterProfile p) => encodeJob(design, p);

  /// THE one placement pipeline: every label that reaches a label printer (alignment test, ruler, product labels, batches, reprints) is encoded
  /// here. The profile's media alignment and X/Y offset decide the SIZE and where the content sits inside the image ([PrinterProfileOffset.place]);
  /// nothing else may build its own SIZE or raster.
  static Future<List<int>> encodeJob(LabelJob design, PrinterProfile p) async {
    final placed = p.place(design);
    final job = placed.job, pp = placed.profile;
    final driver = PrintDrivers.of(p.language);
    final needRaster = !driver.supportsNativeLabels || job.rasterOn(p);
    return driver.encodeLabel(job, pp, bitmap: needRaster ? await PrintRasterizer.label(job, dpi: p.dpi) : null);
  }

  Future<LabelRunResult> print({
    required PrinterProfile profile,
    required List<LabelJob> jobs,
    void Function(int sent, int total)? onProgress,
    bool Function()? shouldCancel,
  }) async {
    final total = jobs.fold<int>(0, (a, j) => a + j.copies);
    var sent = 0;
    onProgress?.call(0, total);
    for (final j in jobs) {
      if (shouldCancel?.call() ?? false) return LabelRunResult(sent: sent, total: total, cancelled: true);
      final List<int> bytes;
      try {
        bytes = await encode(j, profile);
      } catch (_) {
        return LabelRunResult(sent: sent, total: total, error: 'Could not prepare the label. Check the barcode and the template.');
      }
      final r = await dispatcher.send(profile, bytes);
      if (!r.ok) return LabelRunResult(sent: sent, total: total, error: r.error);
      sent += j.copies;
      onProgress?.call(sent, total);
    }
    return LabelRunResult(sent: sent, total: total);
  }

  /// The no-label-printer route: the A4 sticker sheet as PDF (shown through system print / share by the caller).
  Future<Uint8List> sheetPdf({required StickerSheetLayout layout, required LabelTemplate template, required List<LabelItem> items, required String currency, required int exponent, String storeName = '', int startIndex = 0, double offsetXmm = 0, double offsetYmm = 0}) =>
      StickerSheetPdf.build(layout: layout, template: template, items: items, currency: currency, exponent: exponent, storeName: storeName, startIndex: startIndex, offsetXmm: offsetXmm, offsetYmm: offsetYmm);
}
