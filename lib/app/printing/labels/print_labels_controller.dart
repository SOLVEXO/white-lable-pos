import 'dart:async';
import 'dart:typed_data';

import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/data/services/store_branding_service.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/manager_approval_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_reports/controllers/reports_common.dart';
import 'package:solvexo_pos/utils/pos_role.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/printing/labels/label_layout.dart';
import 'package:solvexo_pos/app/printing/labels/label_print_service.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/labels/label_template_store.dart';
import 'package:solvexo_pos/app/printing/labels/sticker_sheet.dart';
import 'package:solvexo_pos/app/printing/labels/label_size.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/pdf_fallback.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/utils/money.dart';
import 'package:solvexo_pos/utils/receipt_logo.dart';

enum LabelDestination { printer, sheet }

/// "Print labels": the items and their quantities, the template, the destination (the label printer, or an A4 sticker sheet as PDF when
/// there is no label printer) and the run itself with progress and Cancel. Every entry point (product page, received stock, stock list,
/// price change) builds this with its own items; nothing else differs.
class PrintLabelsController extends GetxController {
  PrintLabelsController({
    required List<LabelItem> items,
    LabelTemplateStore? templateStore,
    ThermalPrinterService? printer,
    LabelPrintService? service,
    PdfFallbackOutput? output,
    String? storeId,
    String? storeName,
    String? currency,
    int? exponent,
    this.title = 'Print labels',
    PosRepository? repository,
    bool? isManager,
    Future<String?> Function()? approval,
    bool Function()? online,
  })  : _initial = items,
        _templates = templateStore ?? LabelTemplateStore(),
        _printerOverride = printer,
        _serviceOverride = service,
        output = output ?? PdfFallbackOutput(),
        _storeIdOverride = storeId,
        _storeName = storeName,
        _currency = currency,
        _exponent = exponent,
        _repoOverride = repository,
        _isManagerOverride = isManager,
        _approvalOverride = approval,
        _onlineOverride = online;

  final List<LabelItem> _initial;
  final LabelTemplateStore _templates;
  final ThermalPrinterService? _printerOverride;
  final LabelPrintService? _serviceOverride;
  final PdfFallbackOutput output;
  final String? _storeIdOverride, _storeName, _currency;
  final int? _exponent;
  final String title;
  final PosRepository? _repoOverride;
  final bool? _isManagerOverride;
  final Future<String?> Function()? _approvalOverride;
  final bool Function()? _onlineOverride;
  late final PosRepository _repo = _repoOverride ?? PosRepository();

  static const maxPerItem = 999;
  static const maxPerRun = 2000;

  final RxList<LabelItem> items = <LabelItem>[].obs;
  final RxList<LabelTemplate> templates = <LabelTemplate>[LabelTemplate.builtinDefault].obs;
  final Rx<LabelTemplate> template = LabelTemplate.builtinDefault.obs;
  final Rx<LabelDestination> destination = LabelDestination.printer.obs;
  final Rx<StickerSheetLayout> sheetLayout = StickerSheetLayout.all[1].obs;
  final RxInt startCell = 1.obs; // 1-based on the sheet
  final Rxn<PrinterProfile> profile = Rxn<PrinterProfile>();
  final RxBool printing = false.obs;
  final RxInt sent = 0.obs;
  final RxInt total = 0.obs;
  final RxnString error = RxnString();
  final RxnString notice = RxnString();
  /// "N items have no barcode": shown instead of printing, until the owner generates them or cancels.
  final RxBool askGenerate = false.obs;
  final RxBool generating = false.obs;
  final Rx<SheetCalibration> calibration = SheetCalibration.zero.obs;
  final Rxn<LogoBitmap> preview = Rxn<LogoBitmap>();
  bool _cancel = false;
  int _previewSeq = 0;

  ThermalPrinterService get _printer => _printerOverride ?? Get.find<ThermalPrinterService>();
  late final LabelPrintService _service = _serviceOverride ?? LabelPrintService(dispatcher: _printer.dispatcher);

  String get storeName => _storeName ?? StoreBrandingService.maybe?.storeName.value ?? '';
  String get currency => _currency ?? Money.currency;
  int get exponent => _exponent ?? Money.exponent;
  Future<String> _storeId() async => _storeIdOverride ?? (await AppPreferences.getStoreId()) ?? '';

  int get totalLabels => LabelPrintService.totalLabels(items);
  bool get hasPrinter => profile.value != null;
  List<LabelItem> get chosen => [for (final i in items) if (i.qty > 0) i];
  /// A label never carries a code the till cannot find: an item without a barcode is not printed (and there is no SKU fallback).
  int get itemsWithoutBarcode => chosen.where((i) => !i.hasBarcode).length;
  /// Has a barcode, but with characters no printer can draw (it would print as a different code).
  int get itemsUnprintable => chosen.where((i) => i.hasBarcode && resolveBarcode(template.value, i).value == null).length;
  bool get overLimit => totalLabels > maxPerRun;
  bool get canPrint => !printing.value && totalLabels > 0 && !overLimit && (destination.value == LabelDestination.sheet || hasPrinter);

  @override
  void onInit() {
    super.onInit();
    items.assignAll(_initial);
    _pickProfile();
    unawaited(_loadCalibration());
    if (!hasPrinter) destination.value = LabelDestination.sheet;
    unawaited(_loadTemplates());
  }

  void _pickProfile() {
    try {
      profile.value = _printer.profileFor(PrinterRole.label);
    } catch (_) {
      profile.value = null; // no printer service registered (plain widget tests)
    }
  }

  Future<void> _loadTemplates() async {
    final local = await _templates.load();
    _setTemplates(local);
    final fresh = await _templates.refresh(await _storeId());
    _setTemplates(fresh);
  }

  void _setTemplates(List<LabelTemplate> l) {
    final keep = template.value.id;
    templates.assignAll(l);
    template.value = l.firstWhere((t) => t.id == keep, orElse: () => LabelTemplateStore.defaultOf(l));
    unawaited(refreshPreview());
  }

  /// Called after the template editor saved.
  Future<void> reloadTemplates() async => _setTemplates(await _templates.load());

  void pickTemplate(LabelTemplate t) {
    template.value = t;
    unawaited(refreshPreview());
  }

  void setDestination(LabelDestination d) {
    if (d == LabelDestination.printer && !hasPrinter) return;
    destination.value = d;
    unawaited(refreshPreview());
  }

  int _calibSeq = 0;

  /// Loads the saved shift for the current layout; ignored when the layout changed or the owner nudged it while the read was running.
  Future<void> _loadCalibration() async {
    final seq = ++_calibSeq;
    final c = await SheetCalibration.load(sheetLayout.value.id);
    if (seq == _calibSeq) calibration.value = c;
  }

  /// Nudges this device's A4 print position for the current layout (±5 mm, 0.5 mm steps) and remembers it.
  Future<void> setCalibration({double? xMm, double? yMm}) async {
    _calibSeq++;
    calibration.value = calibration.value.copyWith(xMm: xMm, yMm: yMm);
    await SheetCalibration.save(sheetLayout.value.id, calibration.value);
  }

  /// The outlines-only page for the current layout and calibration.
  Future<Uint8List> alignmentPdf() => StickerSheetAlignment.build(sheetLayout.value, offsetXmm: calibration.value.xMm, offsetYmm: calibration.value.yMm);

  Future<void> printAlignmentTest({PrintFallback action = PrintFallback.systemPrint}) async {
    final msg = await output.run(action, await alignmentPdf(), 'label-sheet-alignment');
    if (msg != null) error.value = msg;
  }

  void setSheet(StickerSheetLayout l) {
    sheetLayout.value = l;
    unawaited(_loadCalibration());
    startCell.value = startCell.value.clamp(1, l.perSheet);
    unawaited(refreshPreview());
  }

  /// Prints THIS run on another label size (the preview follows at once). The printer profile saved on the device is not changed: change the
  /// size there, in Settings → Printers, to make it the printer's size for good.
  void setLabelSize(LabelSize s) {
    final p = profile.value;
    if (p == null) return;
    profile.value = p.copyWith(widthMm: s.widthMm, heightMm: s.heightMm, gapMm: s.gapMm);
    unawaited(refreshPreview());
  }

  void setStart(int cell) => startCell.value = cell.clamp(1, sheetLayout.value.perSheet);

  void setQty(int index, int qty) {
    if (index < 0 || index >= items.length) return;
    items[index] = items[index].withQty(qty.clamp(0, maxPerItem));
    unawaited(refreshPreview());
  }

  /// The size a label really prints at: the A4 sheet's cell, or the label printer profile's size (which wins over the template's own size —
  /// see [LabelPrintService.jobs]); the template's own size only when there is no printer size. The preview, the template list and the print
  /// all use this one answer.
  (double, double) get effectiveSizeMm {
    if (destination.value == LabelDestination.sheet) return (sheetLayout.value.labelWmm.round().toDouble(), sheetLayout.value.labelHmm.round().toDouble());
    final p = profile.value;
    return (p != null && p.widthMm > 0 ? p.widthMm : template.value.widthMm.toDouble(), p != null && p.heightMm > 0 ? p.heightMm : template.value.heightMm.toDouble());
  }

  /// The label exactly as it will print (the same layout and the same 1-bit dots), for the first item with a quantity.
  Future<void> refreshPreview() async {
    final seq = ++_previewSeq;
    final it = chosen.isEmpty ? (items.isEmpty ? null : items.first) : chosen.first;
    if (it == null) {
      preview.value = null;
      return;
    }
    try {
      final toSheet = destination.value == LabelDestination.sheet;
      final p = profile.value;
      final dpi = toSheet || p == null ? 300 : p.dpi;
      final job = LabelLayout.build(
        template.value,
        it,
        dpi: dpi,
        currency: currency,
        exponent: exponent,
        storeName: storeName,
        widthMm: effectiveSizeMm.$1,
        heightMm: effectiveSizeMm.$2,
        native: !toSheet && p?.mode == PrintMode.native,
      );
      final bmp = await PrintRasterizer.label(job, dpi: dpi, nativeFonts: !toSheet && p?.mode == PrintMode.native);
      if (seq == _previewSeq) preview.value = bmp;
    } catch (_) {
      if (seq == _previewSeq) preview.value = null;
    }
  }

  void cancelGenerate() => askGenerate.value = false;

  /// "Generate barcodes now": a store-only EAN-13 for just the chosen items that have none (the same server route as the item screen; a manager
  /// approves on a cashier's till). Stops at the first failure with its reason; the ones already generated are kept.
  Future<void> generateMissing() async {
    if (generating.value) return;
    error.value = null;
    notice.value = null;
    if (!(_onlineOverride ?? reportsOnline)()) {
      error.value = 'Generating barcodes needs an internet connection.';
      return;
    }
    if (_onlineOverride == null && !ServerCapabilities.has('barcodeGenerate')) {
      error.value = 'This server cannot generate barcodes yet. Add them in Products & pricing.';
      return;
    }
    generating.value = true;
    try {
      final isManager = _isManagerOverride ?? await PosRole.isCurrentEmployeeManager();
      String? token;
      if (!isManager) {
        token = await (_approvalOverride ?? () => ManagerApproval.request(reason: 'Generating barcodes needs a manager.', repository: _repo))();
        if (token == null) return; // approval cancelled
      }
      final sid = await _storeId();
      var done = 0;
      for (var i = 0; i < items.length; i++) {
        final it = items[i];
        if (it.qty == 0 || it.hasBarcode) continue;
        if (it.variantId.isEmpty) {
          error.value = '${it.name} cannot be given a barcode from here. Add one in Products & pricing.';
          return;
        }
        final r = await _repo.generateVariantBarcode(sid, it.variantId, approverToken: token);
        if (!r.success || r.barcode == null) {
          error.value = '${it.name}: ${r.message ?? 'Could not generate a barcode.'}${done > 0 ? ' $done already generated.' : ''}';
          return;
        }
        items[i] = it.withBarcode(r.barcode!);
        done++;
      }
      askGenerate.value = false;
      notice.value = '$done ${done == 1 ? 'barcode' : 'barcodes'} generated and saved. Check the label, then print.';
      await refreshPreview();
    } finally {
      generating.value = false;
    }
  }

  void cancel() {
    if (printing.value) _cancel = true;
  }

  /// Runs the print (printer) or builds the A4 sheet PDF and opens the system print dialog (sheet). Never throws.
  Future<void> run({PrintFallback sheetAction = PrintFallback.systemPrint}) async {
    if (!canPrint) return;
    error.value = null;
    notice.value = null;
    if (itemsWithoutBarcode > 0) {
      askGenerate.value = true; // nothing is printed until every label has a code the till can scan
      return;
    }
    if (itemsUnprintable > 0) {
      error.value = '${itemsUnprintable == 1 ? 'An item has' : '$itemsUnprintable items have'} a barcode with characters a printer cannot draw. Fix the barcode in Products & pricing.';
      return;
    }
    _cancel = false;
    printing.value = true;
    try {
      if (destination.value == LabelDestination.printer) {
        await _printOnPrinter();
      } else {
        await _sheet(sheetAction);
      }
    } finally {
      printing.value = false;
    }
  }

  Future<void> _printOnPrinter() async {
    final p = profile.value!;
    final jobs = _service.jobs(template.value, chosen, profile: p, currency: currency, exponent: exponent, storeName: storeName);
    total.value = totalLabels;
    sent.value = 0;
    final r = await _service.print(profile: p, jobs: jobs, onProgress: (s, t) {
      sent.value = s;
      total.value = t;
    }, shouldCancel: () => _cancel);
    if (r.ok) {
      notice.value = '${r.sent} ${r.sent == 1 ? 'label' : 'labels'} sent to ${p.name}.';
    } else if (r.cancelled) {
      notice.value = 'Cancelled. ${r.sent} of ${r.total} labels were already sent.';
    } else {
      error.value = '${r.error ?? 'Printing failed.'}${r.sent > 0 ? ' ${r.sent} of ${r.total} labels were printed before it stopped.' : ''} You can print an A4 sticker sheet instead.';
    }
  }

  Future<Uint8List> sheetPdf() => _service.sheetPdf(layout: sheetLayout.value, template: template.value, items: chosen, currency: currency, exponent: exponent, storeName: storeName, startIndex: startCell.value - 1, offsetXmm: calibration.value.xMm, offsetYmm: calibration.value.yMm);

  Future<void> _sheet(PrintFallback action) async {
    final pages = planSheets(sheetLayout.value, totalLabels, startIndex: startCell.value - 1).length;
    final msg = await output.run(action, await sheetPdf(), 'labels');
    if (msg != null) {
      error.value = msg;
    } else {
      notice.value = 'A4 sticker sheet ready: $totalLabels ${totalLabels == 1 ? 'label' : 'labels'} on $pages ${pages == 1 ? 'sheet' : 'sheets'}.';
    }
  }
}
