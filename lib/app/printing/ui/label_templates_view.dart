import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/printing/labels/label_layout.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/labels/label_templates_controller.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/app/printing/ui/label_preview.dart';
import 'package:solvexo_pos/app/printing/ui/label_size_picker.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/money.dart';
import 'package:solvexo_pos/utils/receipt_logo.dart';

/// Label templates: size (the shared size picker: presets, custom, saved), what is printed, the barcode type, with a live preview of the exact dots.
class LabelTemplatesView extends StatefulWidget {
  const LabelTemplatesView({super.key, this.controller, this.sizeLibrary});
  final LabelTemplatesController? controller;

  /// Tests share one library of saved sizes; by default the picker makes its own.
  final LabelSizeLibrary? sizeLibrary;
  @override
  State<LabelTemplatesView> createState() => _LabelTemplatesViewState();
}

class _LabelTemplatesViewState extends State<LabelTemplatesView> {
  late final LabelTemplatesController c = widget.controller ?? LabelTemplatesController();
  final _name = TextEditingController();
  LogoBitmap? _bmp;
  int _seq = 0;
  String _synced = '';
  final _workers = <Worker>[];

  static const _sample = LabelItem(name: 'Organic Coffee Beans 1kg', variant: 'Dark roast', priceMinor: 125000, barcode: '2000000000015', sku: 'COF-1', lot: 'L42');

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) Get.put(c, tag: 'tpl-${identityHashCode(c)}');
    _workers..add(ever<List<LabelTemplate>>(c.templates, (_) => _sync()))..add(ever<int>(c.selected, (_) => _sync()));
    _sync();
  }

  /// Keeps the text fields in step with the selected template (only when it is a different one, so typing is never overwritten).
  void _sync() {
    if (c.templates.isEmpty) return;
    final t = c.current;
    final key = t.id;
    if (_synced != key) {
      _synced = key;
      _name.text = t.name;
    }
    _render();
  }

  Future<void> _render() async {
    final seq = ++_seq;
    final t = c.current;
    if (t.problem != null) return;
    final job = LabelLayout.build(t, _sample, dpi: 203, currency: Money.currency, exponent: Money.exponent, storeName: 'Corner Cafe');
    final b = await PrintRasterizer.label(job, dpi: 203);
    if (mounted && seq == _seq) setState(() => _bmp = b);
  }

  @override
  void dispose() {
    for (final w in _workers) {
      w.dispose();
    }
    _name.dispose();
    if (widget.controller == null) Get.delete<LabelTemplatesController>(tag: 'tpl-${identityHashCode(c)}', force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return AppPage(
      title: 'Label templates'.tr,
      maxWidth: 560,
      body: Obx(() {
        if (c.templates.isEmpty) return const Center(child: CircularProgressIndicator());
        final cur = c.current;
        return ListView(
          padding: const EdgeInsets.fromLTRB(Space.s4, Space.s2, Space.s4, Space.s6),
          children: [
            LabelPreview(bitmap: _bmp),
            const SizedBox(height: Space.s2),
            Text('Sample item · the preview is exactly the dots that print'.tr, style: t.caption.copyWith(color: p.textMuted)),
            const SizedBox(height: Space.s3),
            Wrap(spacing: Space.s2, runSpacing: Space.s1, children: [
              for (var i = 0; i < c.templates.length; i++)
                ChoiceChip(key: Key('tplChip_$i'), label: Text(c.templates[i].isDefault ? '${c.templates[i].name} ★' : c.templates[i].name), selected: c.selected.value == i, onSelected: (_) => c.select(i)),
              ActionChip(key: const Key('tplAdd'), avatar: const Icon(Icons.add_rounded, size: 18), label: Text('New'.tr), onPressed: c.add),
            ]),
            const SizedBox(height: Space.s3),
            AppTextField(key: const Key('tplName'), label: 'Name'.tr, controller: _name, onChanged: c.rename),
            const SizedBox(height: Space.s3),
            LabelSizePicker(
              key: const Key('tplSizePicker'),
              widthMm: cur.widthMm,
              heightMm: cur.heightMm,
              maxWidthMm: LabelTemplate.maxWidthMm,
              library: widget.sizeLibrary,
              fitProblem: (w, h) => LabelLayout.fitProblem(cur, w, h),
              onChanged: (s) => c.setSize(s.widthMm, s.heightMm),
            ),
            const SizedBox(height: Space.s3),
            Text('Barcode'.tr, style: t.subtitle.copyWith(color: p.textPrimary)),
            const SizedBox(height: Space.s1),
            SegmentedButton<LabelBarcodeType>(
              key: const Key('tplBarcode'),
              segments: [ButtonSegment(value: LabelBarcodeType.ean13, label: Text('EAN-13'.tr)), ButtonSegment(value: LabelBarcodeType.code128, label: Text('Code 128'.tr))],
              selected: {cur.barcodeType},
              onSelectionChanged: (s) => c.setBarcode(s.first),
            ),
            Padding(padding: const EdgeInsets.only(top: Space.s1), child: Text('EAN-13 is used only when the item\'s code is a valid EAN-13; any other code prints as Code 128.'.tr, style: t.caption.copyWith(color: p.textMuted))),
            const SizedBox(height: Space.s2),
            _sw('Store name', 'tplShowStore', cur.showStoreName, (v) => c.setShow(store: v)),
            _sw('Variant', 'tplShowVariant', cur.showVariant, (v) => c.setShow(variant: v)),
            _sw('Price', 'tplShowPrice', cur.showPrice, (v) => c.setShow(price: v)),
            _sw('SKU', 'tplShowSku', cur.showSku, (v) => c.setShow(sku: v)),
            _sw('Lot', 'tplShowLot', cur.showLot, (v) => c.setShow(lot: v)),
            _sw('Expiry date', 'tplShowExpiry', cur.showExpiry, (v) => c.setShow(expiry: v)),
            const SizedBox(height: Space.s2),
            if (c.error.value != null) Text(c.error.value!, key: const Key('tplError'), style: t.body.copyWith(color: p.dangerFg)),
            if (c.problem != null && c.error.value == null) Text(c.problem!, key: const Key('tplProblem'), style: t.caption.copyWith(color: p.dangerFg)),
            if (c.notice.value != null) Text(c.notice.value!, key: const Key('tplNotice'), style: t.body.copyWith(color: p.successFg)),
            const SizedBox(height: Space.s2),
            Row(children: [
              Expanded(child: AppButton(key: const Key('tplDefault'), label: cur.isDefault ? 'Default template'.tr : 'Make default'.tr, variant: AppButtonVariant.secondary, onPressed: cur.isDefault ? null : c.makeDefault)),
              const SizedBox(width: Space.s2),
              Expanded(child: AppButton(key: const Key('tplDuplicate'), label: 'Duplicate'.tr, variant: AppButtonVariant.secondary, onPressed: c.duplicate)),
              const SizedBox(width: Space.s2),
              Expanded(child: AppButton(key: const Key('tplDelete'), label: 'Delete'.tr, variant: AppButtonVariant.ghost, onPressed: c.templates.length > 1 ? c.delete : null)),
            ]),
            const SizedBox(height: Space.s3),
            AppButton(key: const Key('tplSave'), label: 'Save'.tr, loading: c.saving.value, onPressed: !c.dirty.value || c.saving.value || c.problem != null ? null : c.save),
          ],
        );
      }),
    );
  }

  Widget _sw(String label, String key, bool v, ValueChanged<bool> on) => SwitchListTile.adaptive(key: Key(key), dense: true, contentPadding: EdgeInsets.zero, title: Text(label), value: v, onChanged: on);
}
