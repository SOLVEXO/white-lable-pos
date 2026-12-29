import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/labels/print_labels_controller.dart';
import 'package:solvexo_pos/app/printing/labels/sticker_sheet.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/labels/label_layout.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart' show mmText;
import 'package:solvexo_pos/app/printing/ui/label_preview.dart';
import 'package:solvexo_pos/app/printing/ui/label_size_picker.dart';
import 'package:solvexo_pos/app/printing/ui/label_templates_view.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// Opens "Print labels" for [items] (the quantity of each is editable; 0 leaves one out). Every entry point uses this.
Future<void> showPrintLabels(List<LabelItem> items, {String title = 'Print labels', String? currency, int? exponent, PrintLabelsController? controller}) {
  final c = controller ?? PrintLabelsController(items: items, title: title, currency: currency, exponent: exponent);
  final tag = 'labels-${identityHashCode(c)}';
  Get.put(c, tag: tag);
  return AppBottomSheet.showGet<void>(PrintLabelsBody(controller: c), title: title).whenComplete(() => Get.delete<PrintLabelsController>(tag: tag, force: true));
}

class PrintLabelsBody extends StatelessWidget {
  const PrintLabelsBody({super.key, required this.controller, this.sizeLibrary});
  final PrintLabelsController controller;

  /// Tests share one library of saved label sizes; by default the picker makes its own.
  final LabelSizeLibrary? sizeLibrary;
  PrintLabelsController get c => controller;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return Obx(() {
      final toSheet = c.destination.value == LabelDestination.sheet;
      final n = c.totalLabels;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LabelPreview(bitmap: c.preview.value),
          const SizedBox(height: Space.s3),
          Row(
            children: [
              Expanded(
                child: KeyedSubtree(
                  key: const Key('labelTemplatePicker'),
                  child: DropdownButtonFormField<String>(
                  key: ValueKey('tpl:${c.template.value.id}:${c.effectiveSizeMm}'),
                  initialValue: c.templates.any((e) => e.id == c.template.value.id) ? c.template.value.id : null,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: 'Template'.tr),
                  items: [for (final e in c.templates) DropdownMenuItem(value: e.id, child: Text('${_plainName(e.name)} · ${mmText(c.effectiveSizeMm.$1)} × ${mmText(c.effectiveSizeMm.$2)} mm', overflow: TextOverflow.ellipsis))],
                  onChanged: (id) {
                    final e = c.templates.firstWhereOrNull((x) => x.id == id);
                    if (e != null) c.pickTemplate(e);
                  },
                ),
                ),
              ),
              const SizedBox(width: Space.s2),
              IconButton(
                key: const Key('labelEditTemplates'),
                tooltip: 'Edit templates'.tr,
                icon: const Icon(Icons.tune_rounded),
                onPressed: () async {
                  await Get.to<void>(() => const LabelTemplatesView());
                  await c.reloadTemplates();
                },
              ),
            ],
          ),
          const SizedBox(height: Space.s3),
          for (var i = 0; i < c.items.length; i++) _ItemRow(c: c, index: i),
          if (c.itemsWithoutBarcode > 0 && !c.askGenerate.value)
            Padding(
              padding: const EdgeInsets.only(top: Space.s1),
              child: Text(
                '${c.itemsWithoutBarcode} ${c.itemsWithoutBarcode == 1 ? 'item has' : 'items have'} no barcode and will not print until it has one.',
                key: const Key('labelNoBarcodeNote'),
                style: t.caption.copyWith(color: p.warningFg),
              ),
            ),
          if (c.askGenerate.value) _GeneratePrompt(c: c),
          const SizedBox(height: Space.s3),
          SegmentedButton<LabelDestination>(
            key: const Key('labelDestination'),
            segments: [
              ButtonSegment(value: LabelDestination.printer, label: Text(c.hasPrinter ? 'Label printer'.tr : 'No label printer'.tr), enabled: c.hasPrinter, icon: const Icon(Icons.print_outlined)),
              ButtonSegment(value: LabelDestination.sheet, label: Text('A4 sticker sheet'.tr), icon: Icon(Icons.grid_view_rounded)),
            ],
            selected: {c.destination.value},
            onSelectionChanged: (s) => c.setDestination(s.first),
          ),
          if (!c.hasPrinter)
            Padding(padding: const EdgeInsets.only(top: Space.s1), child: Text('Add a label printer in Settings → Printers to print straight to it. Until then, print an A4 sticker sheet.'.tr, key: const Key('labelNoPrinterNote'), style: t.caption.copyWith(color: p.textMuted))),
          if (!toSheet && c.profile.value != null) ...[
            Padding(padding: const EdgeInsets.only(top: Space.s1), child: Text('${c.profile.value!.name} · ${c.profile.value!.language.name.toUpperCase()}', style: t.caption.copyWith(color: p.textMuted))),
            const SizedBox(height: Space.s2),
            LabelSizePicker(
              key: const Key('printSizePicker'),
              widthMm: c.profile.value!.widthMm,
              heightMm: c.profile.value!.heightMm == 0 ? 30 : c.profile.value!.heightMm,
              gapMm: c.profile.value!.gapMm,
              maxWidthMm: c.profile.value!.headWidthMm,
              library: sizeLibrary,
              fitProblem: (w, h) => LabelLayout.fitProblem(c.template.value, w, h, dpi: c.profile.value!.dpi),
              onChanged: c.setLabelSize,
            ),
          ],
          if (toSheet) ...[
            const SizedBox(height: Space.s2),
            DropdownButtonFormField<String>(
              key: ValueKey('sheet:${c.sheetLayout.value.id}'),
              initialValue: c.sheetLayout.value.id,
              isExpanded: true,
              decoration: InputDecoration(labelText: 'Sheet layout'.tr),
              items: [for (final l in StickerSheetLayout.all) DropdownMenuItem(value: l.id, child: Text(l.name, overflow: TextOverflow.ellipsis))],
              onChanged: (id) => c.setSheet(StickerSheetLayout.byId(id ?? '')),
            ),
            const SizedBox(height: Space.s2),
            Row(
              children: [
                Expanded(child: Text('Start at label @a0 of @a1 (skip the used ones)'.trParams({'a0': '${c.startCell.value}', 'a1': '${c.sheetLayout.value.perSheet}'}), style: t.body.copyWith(color: p.textPrimary))),
                QuantityStepper(value: c.startCell.value, min: 1, max: c.sheetLayout.value.perSheet, onChanged: c.setStart),
              ],
            ),
            const SizedBox(height: Space.s1),
            AppButton(
              key: const Key('labelCalibrate'),
              label: c.calibration.value.isZero ? 'Calibrate sheet alignment'.tr : 'Alignment: X ${_mm(c.calibration.value.xMm)}, Y ${_mm(c.calibration.value.yMm)} mm',
              icon: Icons.straighten_rounded,
              variant: AppButtonVariant.ghost,
              onPressed: () => Get.to<void>(() => SheetCalibrationView(controller: c)),
            ),
          ],
          const SizedBox(height: Space.s3),
          if (c.error.value != null) Padding(padding: const EdgeInsets.only(bottom: Space.s2), child: Text(c.error.value!, key: const Key('labelError'), style: t.body.copyWith(color: p.dangerFg))),
          if (c.notice.value != null) Padding(padding: const EdgeInsets.only(bottom: Space.s2), child: Text(c.notice.value!, key: const Key('labelNotice'), style: t.body.copyWith(color: p.successFg))),
          if (c.overLimit) Padding(padding: const EdgeInsets.only(bottom: Space.s2), child: Text('That is more than @a0 labels at once. Lower a quantity.'.trParams({'a0': '${PrintLabelsController.maxPerRun}'}), style: t.caption.copyWith(color: p.dangerFg))),
          if (c.printing.value) ...[
            LinearProgressIndicator(key: const Key('labelProgress'), value: c.total.value == 0 ? null : c.sent.value / c.total.value),
            const SizedBox(height: Space.s1),
            Text('@a0 of @a1 labels sent'.trParams({'a0': '${c.sent.value}', 'a1': '${c.total.value}'}), key: const Key('labelProgressText'), style: t.caption.copyWith(color: p.textSecondary)),
            const SizedBox(height: Space.s2),
            AppButton(key: const Key('labelCancel'), label: 'Cancel'.tr, variant: AppButtonVariant.secondary, onPressed: c.cancel),
          ] else if (toSheet) ...[
            AppButton(key: const Key('labelPrintSheet'), label: n == 0 ? 'Nothing to print'.tr : 'Print sheet ($n ${n == 1 ? 'label' : 'labels'})', icon: Icons.print_outlined, onPressed: c.canPrint ? () => c.run() : null),
            const SizedBox(height: Space.s2),
            AppButton(key: const Key('labelShareSheet'), label: 'Share as PDF'.tr, icon: Icons.ios_share_rounded, variant: AppButtonVariant.secondary, onPressed: c.canPrint ? () => c.run(sheetAction: PrintFallback.share) : null),
          ] else
            AppButton(key: const Key('labelPrint'), label: n == 0 ? 'Nothing to print'.tr : 'Print $n ${n == 1 ? 'label' : 'labels'}', icon: Icons.print_outlined, onPressed: c.canPrint ? () => c.run() : null),
          if (c.error.value != null && !toSheet && c.totalLabels > 0)
            Padding(padding: const EdgeInsets.only(top: Space.s2), child: AppButton(key: const Key('labelUseSheet'), label: 'Print an A4 sheet instead'.tr, variant: AppButtonVariant.ghost, onPressed: () => c.setDestination(LabelDestination.sheet))),
        ],
      );
    });
  }
}

String _mm(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

/// "N items have no barcode": shown INSTEAD of printing. A label must never carry a code the till cannot find.
class _GeneratePrompt extends StatelessWidget {
  const _GeneratePrompt({required this.c});
  final PrintLabelsController c;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final n = c.itemsWithoutBarcode;
    return Container(
      key: const Key('labelGeneratePrompt'),
      margin: const EdgeInsets.only(top: Space.s2),
      padding: const EdgeInsets.all(Space.s3),
      decoration: BoxDecoration(color: p.warningSoft, borderRadius: BorderRadius.circular(Radii.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$n ${n == 1 ? 'item has' : 'items have'} no barcode', key: const Key('labelGenerateTitle'), style: t.subtitle.copyWith(color: p.warningFg)),
          const SizedBox(height: Space.s1),
          Text('A label without a barcode could not be scanned at the till, so nothing is printed yet. Each item gets its own store-only barcode, saved to the product.'.tr, style: t.caption.copyWith(color: p.warningFg)),
          const SizedBox(height: Space.s2),
          AppButton(key: const Key('labelGenerateNow'), label: 'Generate barcodes now'.tr, loading: c.generating.value, onPressed: c.generating.value ? null : c.generateMissing),
          const SizedBox(height: Space.s1),
          AppButton(key: const Key('labelGenerateCancel'), label: 'Cancel'.tr, variant: AppButtonVariant.ghost, onPressed: c.generating.value ? null : c.cancelGenerate),
        ],
      ),
    );
  }
}

/// This device's A4 print position for the chosen sheet layout (±5 mm, 0.5 mm steps) and the outlines-only test page.
class SheetCalibrationView extends StatelessWidget {
  const SheetCalibrationView({super.key, required this.controller});
  final PrintLabelsController controller;
  PrintLabelsController get c => controller;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return AppPage(
      title: 'Sheet alignment'.tr,
      body: Obx(() {
        final cal = c.calibration.value;
        return ListView(
          padding: const EdgeInsets.all(Space.s4),
          children: [
            Text(c.sheetLayout.value.name, key: const Key('calibLayout'), style: t.subtitle.copyWith(color: p.textPrimary)),
            const SizedBox(height: Space.s1),
            Text('Every printer shifts the page a little. Print the test page, hold it over a real sticker sheet against the light, and nudge until the outlines sit on the sticker edges. Saved on this device for this layout.'.tr, style: t.body.copyWith(color: p.textSecondary)),
            const SizedBox(height: Space.s4),
            _MmStepper(keyPrefix: 'calibX', label: 'Across (X)'.tr, hint: 'positive moves right'.tr, value: cal.xMm, onChanged: (v) => c.setCalibration(xMm: v)),
            const SizedBox(height: Space.s3),
            _MmStepper(keyPrefix: 'calibY', label: 'Down (Y)'.tr, hint: 'positive moves down'.tr, value: cal.yMm, onChanged: (v) => c.setCalibration(yMm: v)),
            const SizedBox(height: Space.s2),
            if (!cal.isZero) AppButton(key: const Key('calibReset'), label: 'Reset to 0'.tr, variant: AppButtonVariant.ghost, onPressed: () async {
              await c.setCalibration(xMm: 0, yMm: 0);
            }),
            const SizedBox(height: Space.s3),
            if (c.error.value != null) Padding(padding: const EdgeInsets.only(bottom: Space.s2), child: Text(c.error.value!, style: t.body.copyWith(color: p.dangerFg))),
            AppButton(key: const Key('calibPrintTest'), label: 'Print alignment test'.tr, icon: Icons.print_outlined, onPressed: () => c.printAlignmentTest()),
            const SizedBox(height: Space.s2),
            AppButton(key: const Key('calibShareTest'), label: 'Share test page as PDF'.tr, icon: Icons.ios_share_rounded, variant: AppButtonVariant.secondary, onPressed: () => c.printAlignmentTest(action: PrintFallback.share)),
          ],
        );
      }),
    );
  }
}

class _MmStepper extends StatelessWidget {
  const _MmStepper({required this.keyPrefix, required this.label, required this.hint, required this.value, required this.onChanged});
  final String keyPrefix, label, hint;
  final double value;
  final ValueChanged<double> onChanged;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return Row(
      children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: t.subtitle.copyWith(color: p.textPrimary)),
            Text(hint, style: t.caption.copyWith(color: p.textMuted)),
          ]),
        ),
        IconButton.filledTonal(key: Key('${keyPrefix}Minus'), tooltip: 'Less'.tr, onPressed: value <= -SheetCalibration.maxMm ? null : () => onChanged(value - SheetCalibration.stepMm), icon: const Icon(Icons.remove_rounded)),
        SizedBox(width: 84, child: Text('${value > 0 ? '+' : ''}${_mm(value)} mm', key: Key('${keyPrefix}Value'), textAlign: TextAlign.center, style: t.subtitle.copyWith(color: p.textPrimary))),
        IconButton.filledTonal(key: Key('${keyPrefix}Plus'), tooltip: 'More'.tr, onPressed: value >= SheetCalibration.maxMm ? null : () => onChanged(value + SheetCalibration.stepMm), icon: const Icon(Icons.add_rounded)),
      ],
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.c, required this.index});
  final PrintLabelsController c;
  final int index;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    // the Obx lives HERE (not on the parent list), so only this row rebuilds when its quantity changes
    return Obx(() {
      final it = c.items[index];
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s1),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.subtitle.copyWith(color: p.textPrimary)),
                  if (it.variant.isNotEmpty || it.sku.isNotEmpty) Text([if (it.variant.isNotEmpty) it.variant, if (it.sku.isNotEmpty) it.sku].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption.copyWith(color: p.textSecondary)),
                ],
              ),
            ),
            QuantityStepper(key: Key('labelQty_$index'), value: it.qty, min: 0, max: PrintLabelsController.maxPerItem, compact: true, onChanged: (v) => c.setQty(index, v)),
          ],
        ),
      );
    });
  }
}

/// A template's name without a size typed into it ("Standard 50 × 30 mm" → "Standard"): the size shown next to the name is the one that will
/// really print (the printer's or the sheet's), so a name must not claim another.
String _plainName(String name) {
  final n = name.replaceFirst(RegExp(r'\s*\d+(\.\d+)?\s*[×xX]\s*\d+(\.\d+)?\s*(mm|in)?\s*$'), '').trim();
  return n.isEmpty ? name : n;
}
