import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/labels/print_labels_controller.dart';
import 'package:solvexo_pos/app/printing/labels/sticker_sheet.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/ui/label_preview.dart';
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
  const PrintLabelsBody({super.key, required this.controller});
  final PrintLabelsController controller;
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
                  key: ValueKey('tpl:${c.template.value.id}'),
                  initialValue: c.templates.any((e) => e.id == c.template.value.id) ? c.template.value.id : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Template'),
                  items: [for (final e in c.templates) DropdownMenuItem(value: e.id, child: Text('${e.name} · ${e.widthMm} × ${e.heightMm} mm', overflow: TextOverflow.ellipsis))],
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
                tooltip: 'Edit templates',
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
          if (c.itemsWithoutBarcode > 0)
            Padding(
              padding: const EdgeInsets.only(top: Space.s1),
              child: Text(
                '${c.itemsWithoutBarcode} ${c.itemsWithoutBarcode == 1 ? 'item has' : 'items have'} no barcode — the SKU is printed as the code. Generate barcodes in Products & pricing to print real ones.',
                key: const Key('labelNoBarcodeNote'),
                style: t.caption.copyWith(color: p.warningFg),
              ),
            ),
          if (c.itemsNothingToScan > 0)
            Padding(padding: const EdgeInsets.only(top: Space.s1), child: Text('${c.itemsNothingToScan} without a barcode or SKU will print without a code.', style: t.caption.copyWith(color: p.warningFg))),
          const SizedBox(height: Space.s3),
          SegmentedButton<LabelDestination>(
            key: const Key('labelDestination'),
            segments: [
              ButtonSegment(value: LabelDestination.printer, label: Text(c.hasPrinter ? 'Label printer' : 'No label printer'), enabled: c.hasPrinter, icon: const Icon(Icons.print_outlined)),
              const ButtonSegment(value: LabelDestination.sheet, label: Text('A4 sticker sheet'), icon: Icon(Icons.grid_view_rounded)),
            ],
            selected: {c.destination.value},
            onSelectionChanged: (s) => c.setDestination(s.first),
          ),
          if (!c.hasPrinter)
            Padding(padding: const EdgeInsets.only(top: Space.s1), child: Text('Add a label printer in Settings → Printers to print straight to it. Until then, print an A4 sticker sheet.', key: const Key('labelNoPrinterNote'), style: t.caption.copyWith(color: p.textMuted))),
          if (!toSheet && c.profile.value != null)
            Padding(padding: const EdgeInsets.only(top: Space.s1), child: Text('${c.profile.value!.name} · ${c.profile.value!.widthMm}${c.profile.value!.heightMm > 0 ? ' × ${c.profile.value!.heightMm}' : ''} mm · ${c.profile.value!.language.name.toUpperCase()}', style: t.caption.copyWith(color: p.textMuted))),
          if (toSheet) ...[
            const SizedBox(height: Space.s2),
            DropdownButtonFormField<String>(
              key: ValueKey('sheet:${c.sheetLayout.value.id}'),
              initialValue: c.sheetLayout.value.id,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Sheet layout'),
              items: [for (final l in StickerSheetLayout.all) DropdownMenuItem(value: l.id, child: Text(l.name, overflow: TextOverflow.ellipsis))],
              onChanged: (id) => c.setSheet(StickerSheetLayout.byId(id ?? '')),
            ),
            const SizedBox(height: Space.s2),
            Row(
              children: [
                Expanded(child: Text('Start at label ${c.startCell.value} of ${c.sheetLayout.value.perSheet} (skip the used ones)', style: t.body.copyWith(color: p.textPrimary))),
                QuantityStepper(value: c.startCell.value, min: 1, max: c.sheetLayout.value.perSheet, onChanged: c.setStart),
              ],
            ),
          ],
          const SizedBox(height: Space.s3),
          if (c.error.value != null) Padding(padding: const EdgeInsets.only(bottom: Space.s2), child: Text(c.error.value!, key: const Key('labelError'), style: t.body.copyWith(color: p.dangerFg))),
          if (c.notice.value != null) Padding(padding: const EdgeInsets.only(bottom: Space.s2), child: Text(c.notice.value!, key: const Key('labelNotice'), style: t.body.copyWith(color: p.successFg))),
          if (c.overLimit) Padding(padding: const EdgeInsets.only(bottom: Space.s2), child: Text('That is more than ${PrintLabelsController.maxPerRun} labels at once. Lower a quantity.', style: t.caption.copyWith(color: p.dangerFg))),
          if (c.printing.value) ...[
            LinearProgressIndicator(key: const Key('labelProgress'), value: c.total.value == 0 ? null : c.sent.value / c.total.value),
            const SizedBox(height: Space.s1),
            Text('${c.sent.value} of ${c.total.value} labels sent', key: const Key('labelProgressText'), style: t.caption.copyWith(color: p.textSecondary)),
            const SizedBox(height: Space.s2),
            AppButton(key: const Key('labelCancel'), label: 'Cancel', variant: AppButtonVariant.secondary, onPressed: c.cancel),
          ] else if (toSheet) ...[
            AppButton(key: const Key('labelPrintSheet'), label: n == 0 ? 'Nothing to print' : 'Print sheet ($n ${n == 1 ? 'label' : 'labels'})', icon: Icons.print_outlined, onPressed: c.canPrint ? () => c.run() : null),
            const SizedBox(height: Space.s2),
            AppButton(key: const Key('labelShareSheet'), label: 'Share as PDF', icon: Icons.ios_share_rounded, variant: AppButtonVariant.secondary, onPressed: c.canPrint ? () => c.run(sheetAction: PrintFallback.share) : null),
          ] else
            AppButton(key: const Key('labelPrint'), label: n == 0 ? 'Nothing to print' : 'Print $n ${n == 1 ? 'label' : 'labels'}', icon: Icons.print_outlined, onPressed: c.canPrint ? () => c.run() : null),
          if (c.error.value != null && !toSheet && c.totalLabels > 0)
            Padding(padding: const EdgeInsets.only(top: Space.s2), child: AppButton(key: const Key('labelUseSheet'), label: 'Print an A4 sheet instead', variant: AppButtonVariant.ghost, onPressed: () => c.setDestination(LabelDestination.sheet))),
        ],
      );
    });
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
