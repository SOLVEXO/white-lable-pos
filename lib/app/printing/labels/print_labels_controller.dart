import 'dart:async';
import 'dart:typed_data';

import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/store_branding_service.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/printing/labels/label_layout.dart';
import 'package:solvexo_pos/app/printing/labels/label_print_service.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/labels/label_template_store.dart';
import 'package:solvexo_pos/app/printing/labels/sticker_sheet.dart';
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
  })  : _initial = items,
        _templates = templateStore ?? LabelTemplateStore(),
        _printerOverride = printer,
        _serviceOverride = service,
        output = output ?? PdfFallbackOutput(),
        _storeIdOverride = storeId,
        _storeName = storeName,
        _currency = currency,
        _exponent = exponent;

  final List<LabelItem> _initial;
  final LabelTemplateStore _templates;
  final ThermalPrinterService? _printerOverride;
  final LabelPrintService? _serviceOverride;
  final PdfFallbackOutput output;
  final String? _storeIdOverride, _storeName, _currency;
  final int? _exponent;
  final String title;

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
  int get itemsWithoutBarcode => chosen.where((i) => !i.hasBarcode).length;
  int get itemsNothingToScan => chosen.where((i) => resolveBarcode(template.value, i).value == null).length;
  bool get overLimit => totalLabels > maxPerRun;
  bool get canPrint => !printing.value && totalLabels > 0 && !overLimit && (destination.value == LabelDestination.sheet || hasPrinter);

  @override
  void onInit() {
    super.onInit();
    items.assignAll(_initial);
    _pickProfile();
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

  void setSheet(StickerSheetLayout l) {
    sheetLayout.value = l;
    startCell.value = startCell.value.clamp(1, l.perSheet);
    unawaited(refreshPreview());
  }

  void setStart(int cell) => startCell.value = cell.clamp(1, sheetLayout.value.perSheet);

  void setQty(int index, int qty) {
    if (index < 0 || index >= items.length) return;
    items[index] = items[index].withQty(qty.clamp(0, maxPerItem));
    unawaited(refreshPreview());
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
        widthMm: toSheet ? sheetLayout.value.labelWmm.round() : (p != null && p.widthMm > 0 ? p.widthMm : null),
        heightMm: toSheet ? sheetLayout.value.labelHmm.round() : (p != null && p.heightMm > 0 ? p.heightMm : null),
        native: !toSheet && p?.mode == PrintMode.native,
      );
      final bmp = await PrintRasterizer.label(job, dpi: dpi);
      if (seq == _previewSeq) preview.value = bmp;
    } catch (_) {
      if (seq == _previewSeq) preview.value = null;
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

  Future<Uint8List> sheetPdf() => _service.sheetPdf(layout: sheetLayout.value, template: template.value, items: chosen, currency: currency, exponent: exponent, storeName: storeName, startIndex: startCell.value - 1);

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
