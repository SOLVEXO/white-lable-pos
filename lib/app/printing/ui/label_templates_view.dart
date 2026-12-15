import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/printing/labels/label_layout.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/labels/label_templates_controller.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/app/printing/ui/label_preview.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/money.dart';
import 'package:solvexo_pos/utils/receipt_logo.dart';

/// Label templates: size (40×30, 50×30, 38×25, 50×25 or custom), what is printed, the barcode type, with a live preview of the exact dots.
class LabelTemplatesView extends StatefulWidget {
  const LabelTemplatesView({super.key, this.controller});
  final LabelTemplatesController? controller;
  @override
  State<LabelTemplatesView> createState() => _LabelTemplatesViewState();
}

class _LabelTemplatesViewState extends State<LabelTemplatesView> {
  late final LabelTemplatesController c = widget.controller ?? LabelTemplatesController();
  final _name = TextEditingController();
  final _w = TextEditingController();
  final _h = TextEditingController();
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
      _w.text = '${t.widthMm}';
      _h.text = '${t.heightMm}';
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
    _w.dispose();
    _h.dispose();
    if (widget.controller == null) Get.delete<LabelTemplatesController>(tag: 'tpl-${identityHashCode(c)}', force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return AppPage(
      title: 'Label templates',
      maxWidth: 560,
      body: Obx(() {
        if (c.templates.isEmpty) return const Center(child: CircularProgressIndicator());
        final cur = c.current;
        return ListView(
          padding: const EdgeInsets.fromLTRB(Space.s4, Space.s2, Space.s4, Space.s6),
          children: [
            LabelPreview(bitmap: _bmp),
            const SizedBox(height: Space.s2),
            Text('Sample item · the preview is exactly the dots that print', style: t.caption.copyWith(color: p.textMuted)),
            const SizedBox(height: Space.s3),
            Wrap(spacing: Space.s2, runSpacing: Space.s1, children: [
              for (var i = 0; i < c.templates.length; i++)
                ChoiceChip(key: Key('tplChip_$i'), label: Text(c.templates[i].isDefault ? '${c.templates[i].name} ★' : c.templates[i].name), selected: c.selected.value == i, onSelected: (_) => c.select(i)),
              ActionChip(key: const Key('tplAdd'), avatar: const Icon(Icons.add_rounded, size: 18), label: const Text('New'), onPressed: c.add),
            ]),
            const SizedBox(height: Space.s3),
            AppTextField(key: const Key('tplName'), label: 'Name', controller: _name, onChanged: c.rename),
            const SizedBox(height: Space.s3),
            Text('Label size', style: t.subtitle.copyWith(color: p.textPrimary)),
            const SizedBox(height: Space.s1),
            Wrap(spacing: Space.s2, runSpacing: Space.s1, children: [
              for (final (w, h) in LabelTemplate.presetSizes)
                ChoiceChip(
                  key: Key('tplSize_${w}x$h'),
                  label: Text('$w × $h mm'),
                  selected: cur.widthMm == w && cur.heightMm == h,
                  onSelected: (_) {
                    _w.text = '$w';
                    _h.text = '$h';
                    c.setSize(w, h);
                  },
                ),
              ChoiceChip(key: const Key('tplSize_custom'), label: const Text('Custom'), selected: !cur.isPresetSize, onSelected: (_) => c.setSize(cur.widthMm + 1, cur.heightMm)),
            ]),
            if (!cur.isPresetSize) ...[
              const SizedBox(height: Space.s2),
              Row(children: [
                Expanded(child: AppTextField(key: const Key('tplWidth'), label: 'Width (mm)', controller: _w, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], onChanged: (v) => c.setSize(int.tryParse(v) ?? 0, cur.heightMm))),
                const SizedBox(width: Space.s2),
                Expanded(child: AppTextField(key: const Key('tplHeight'), label: 'Height (mm)', controller: _h, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], onChanged: (v) => c.setSize(cur.widthMm, int.tryParse(v) ?? 0))),
              ]),
            ],
            const SizedBox(height: Space.s3),
            Text('Barcode', style: t.subtitle.copyWith(color: p.textPrimary)),
            const SizedBox(height: Space.s1),
            SegmentedButton<LabelBarcodeType>(
              key: const Key('tplBarcode'),
              segments: const [ButtonSegment(value: LabelBarcodeType.ean13, label: Text('EAN-13')), ButtonSegment(value: LabelBarcodeType.code128, label: Text('Code 128'))],
              selected: {cur.barcodeType},
              onSelectionChanged: (s) => c.setBarcode(s.first),
            ),
            Padding(padding: const EdgeInsets.only(top: Space.s1), child: Text('EAN-13 is used only when the item\'s code is a valid EAN-13; any other code prints as Code 128.', style: t.caption.copyWith(color: p.textMuted))),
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
              Expanded(child: AppButton(key: const Key('tplDefault'), label: cur.isDefault ? 'Default template' : 'Make default', variant: AppButtonVariant.secondary, onPressed: cur.isDefault ? null : c.makeDefault)),
              const SizedBox(width: Space.s2),
              Expanded(child: AppButton(key: const Key('tplDuplicate'), label: 'Duplicate', variant: AppButtonVariant.secondary, onPressed: c.duplicate)),
              const SizedBox(width: Space.s2),
              Expanded(child: AppButton(key: const Key('tplDelete'), label: 'Delete', variant: AppButtonVariant.ghost, onPressed: c.templates.length > 1 ? c.delete : null)),
            ]),
            const SizedBox(height: Space.s3),
            AppButton(key: const Key('tplSave'), label: 'Save', loading: c.saving.value, onPressed: !c.dirty.value || c.saving.value || c.problem != null ? null : c.save),
          ],
        );
      }),
    );
  }

  Widget _sw(String label, String key, bool v, ValueChanged<bool> on) => SwitchListTile.adaptive(key: Key(key), dense: true, contentPadding: EdgeInsets.zero, title: Text(label), value: v, onChanged: on);
}
