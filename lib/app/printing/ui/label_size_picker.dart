import 'package:get/get.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:solvexo_pos/app/printing/labels/label_size.dart';
import 'package:solvexo_pos/app/printing/labels/label_template_store.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// The store's saved custom label sizes: loaded from the server when it keeps them (synced with the templates) and from the device otherwise;
/// every change is saved at once. One library per picker; they all read the same store, so a size saved in one screen is in the list of the others.
class LabelSizeLibrary extends ChangeNotifier {
  LabelSizeLibrary({LabelTemplateStore? store, String? storeId}) : _store = store ?? LabelTemplateStore(), _storeIdOverride = storeId;
  final LabelTemplateStore _store;
  final String? _storeIdOverride;

  List<LabelSize> saved = const [];
  bool loaded = false;

  /// Set after a save that only reached this device (offline / older server), so the screen can say so.
  String? notice;
  bool _disposed = false;

  Future<String> _sid() async => _storeIdOverride ?? (await AppPreferences.getStoreId()) ?? '';

  int _edits = 0; // a save/delete that happens while a (slow) load is still running wins over the load's older answer

  Future<void> load() async {
    final before = _edits;
    try {
      final got = await _store.refreshSizes(await _sid());
      if (before == _edits) saved = got;
    } catch (_) {
      // a failed read must never break the screen: the list is simply empty until the next try
    }
    loaded = true;
    if (!_disposed) notifyListeners();
  }

  /// null = saved; otherwise why not (a name problem). [id] null adds, an id replaces that size.
  Future<String?> save({String? id, required String name, required double widthMm, required double heightMm, required double gapMm}) async {
    final n = name.trim();
    if (n.isEmpty) return 'Give the size a name.';
    if (n.length > 40) return 'The name can be at most 40 characters.';
    if (saved.any((s) => s.id != id && s.name.toLowerCase() == n.toLowerCase())) return 'A saved size is already called "$n".';
    final sid = id ?? 's${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final one = LabelSize(id: sid, name: n, widthMm: widthMm, heightMm: heightMm, gapMm: gapMm);
    final next = id == null ? [...saved, one] : [for (final s in saved) s.id == id ? one : s];
    await _persist(next);
    return null;
  }

  Future<void> delete(String id) => _persist([for (final s in saved) if (s.id != id) s]);

  Future<void> _persist(List<LabelSize> next) async {
    _edits++;
    saved = next;
    if (!_disposed) notifyListeners();
    final r = await _store.saveSizes(await _sid(), next);
    notice = r.error;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// THE label size picker — the same widget in the add-printer wizard, the printer settings sheet, the template editor and the Print labels sheet.
/// Presets, "Custom size…" (width, height and gap with an mm / inch switch) and the store's saved sizes (name, edit, delete). Valid input is
/// applied at once ([onChanged]), so the caller's preview follows every keystroke; invalid input shows the reason and changes nothing.
class LabelSizePicker extends StatefulWidget {
  const LabelSizePicker({
    super.key,
    required this.widthMm,
    required this.heightMm,
    required this.onChanged,
    this.gapMm = 2,
    this.maxWidthMm = LabelSizes.defaultHeadMm,
    this.library,
    this.fitProblem,
    this.title = 'Label size',
  });
  final double widthMm, heightMm, gapMm;
  final ValueChanged<LabelSize> onChanged;

  /// The widest label allowed: the printer head (108 mm for the DT-150LP).
  final double maxWidthMm;

  /// Tests / callers can share one library; by default the picker makes its own.
  final LabelSizeLibrary? library;

  /// Warning text for a size (null = fits): the caller knows the design that has to fit.
  final String? Function(double widthMm, double heightMm)? fitProblem;
  final String title;

  @override
  State<LabelSizePicker> createState() => _LabelSizePickerState();
}

class _LabelSizePickerState extends State<LabelSizePicker> {
  late final LabelSizeLibrary _lib = widget.library ?? LabelSizeLibrary();
  late final bool _ownsLib = widget.library == null;
  LengthUnit _unit = LengthUnit.mm;
  bool _editing = false;
  String? _editingId; // a saved size being edited (null = a new / unsaved custom size)
  String? _saveError;
  final _name = TextEditingController(), _w = TextEditingController(), _h = TextEditingController(), _gap = TextEditingController();

  @override
  void initState() {
    super.initState();
    _lib.addListener(_onLib);
    if (!_lib.loaded) _lib.load();
  }

  void _onLib() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _lib.removeListener(_onLib);
    if (_ownsLib) _lib.dispose();
    _name.dispose();
    _w.dispose();
    _h.dispose();
    _gap.dispose();
    super.dispose();
  }

  void _fill(double w, double h, double gap) {
    _w.text = LabelSizes.format(w, _unit);
    _h.text = LabelSizes.format(h, _unit);
    _gap.text = LabelSizes.format(gap, _unit);
  }

  void _open({LabelSize? edit}) => setState(() {
        _editing = true;
        _editingId = edit?.id;
        _saveError = null;
        _name.text = edit?.name ?? '';
        _fill(widget.widthMm, widget.heightMm, widget.gapMm);
      });

  double? _num(TextEditingController c) {
    final v = double.tryParse(c.text.trim().replaceAll(',', '.'));
    return v == null || v.isNaN || v.isInfinite ? null : LabelSizes.toMm(v, _unit);
  }

  /// The fields as mm (null when a field is empty or not a number).
  ({double? w, double? h, double? gap}) get _typed => (w: _num(_w), h: _num(_h), gap: _num(_gap));

  String? get _problem {
    final t = _typed;
    return LabelSizes.validate(widthMm: t.w, heightMm: t.h, gapMm: t.gap, maxWidthMm: widget.maxWidthMm, unit: _unit);
  }

  /// Every keystroke: when the fields are a valid size it is applied at once (the caller's preview follows).
  void _typedChanged() {
    setState(() => _saveError = null);
    if (_problem != null) return;
    final t = _typed;
    widget.onChanged(LabelSize(id: _editingId ?? 'custom', name: _name.text.trim().isEmpty ? 'Custom' : _name.text.trim(), widthMm: t.w!, heightMm: t.h!, gapMm: t.gap!));
  }

  void _setUnit(LengthUnit u) {
    if (u == _unit) return;
    final t = _typed;
    setState(() {
      _unit = u;
      _fill(t.w ?? widget.widthMm, t.h ?? widget.heightMm, t.gap ?? widget.gapMm);
    });
  }

  Future<void> _saveSize() async {
    final t = _typed;
    if (_problem != null) return;
    final err = await _lib.save(id: _editingId, name: _name.text, widthMm: t.w!, heightMm: t.h!, gapMm: t.gap!);
    if (!mounted) return;
    if (err != null) {
      setState(() => _saveError = err);
      return;
    }
    final saved = _lib.saved.firstWhere((s) => s.sameAs(t.w!, t.h!, t.gap!) && s.name == _name.text.trim(), orElse: () => LabelSize(id: _editingId ?? 'custom', name: _name.text.trim(), widthMm: t.w!, heightMm: t.h!, gapMm: t.gap!));
    setState(() {
      _editing = false;
      _editingId = null;
    });
    widget.onChanged(saved);
  }

  Future<void> _delete(LabelSize s) async {
    await _lib.delete(s.id);
    if (mounted) setState(() => _editing = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final match = LabelSizes.match(widget.widthMm, widget.heightMm, widget.gapMm, _lib.saved);
    final custom = match == null;
    final warn = widget.fitProblem?.call(widget.widthMm, widget.heightMm);
    final shown = LabelSize(id: 'x', name: '', widthMm: widget.widthMm, heightMm: widget.heightMm, gapMm: widget.gapMm);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.title, style: t.label.copyWith(color: p.textPrimary)),
        const SizedBox(height: Space.s1),
        Wrap(spacing: Space.s2, runSpacing: Space.s1, children: [
          for (final s in LabelSizes.presets) _chip(s, match?.id == s.id && !_editing),
          for (final s in _lib.saved) _chip(s, match?.id == s.id && !_editing, saved: true),
          ChoiceChip(key: const Key('size_custom'), avatar: const Icon(Icons.edit_outlined, size: 16), label: Text('Custom size…'.tr), selected: _editing || custom, onSelected: (_) => _editing ? setState(() => _editing = false) : _open()),
        ]),
        const SizedBox(height: Space.s2),
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          _outline(context, shown),
          const SizedBox(width: Space.s3),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${match != null && !match.builtin ? '${match.name} · ' : ''}${shown.dimsText(_unit)} · gap ${LabelSizes.format(widget.gapMm, _unit)} ${_unit == LengthUnit.mm ? 'mm' : 'in'}', key: const Key('sizeSummary'), style: t.body.copyWith(color: p.textPrimary)),
              if (custom && !_editing) Text('Custom size (not saved)'.tr, key: const Key('sizeUnsaved'), style: t.caption.copyWith(color: p.textMuted)),
            ]),
          ),
        ]),
        if (match != null && !match.builtin && !_editing)
          Row(children: [
            TextButton.icon(key: const Key('sizeEdit'), onPressed: () => _open(edit: match), icon: const Icon(Icons.edit_rounded, size: 18), label: Text('Edit'.tr)),
            TextButton.icon(key: const Key('sizeDelete'), onPressed: () => _delete(match), icon: const Icon(Icons.delete_outline_rounded, size: 18), label: Text('Delete'.tr)),
          ]),
        if (custom && !_editing) TextButton.icon(key: const Key('sizeSaveAs'), onPressed: _open, icon: const Icon(Icons.bookmark_add_outlined, size: 18), label: Text('Save this size…'.tr)),
        if (warn != null)
          Padding(padding: const EdgeInsets.only(top: Space.s1), child: Text(warn, key: const Key('sizeFitWarning'), style: t.caption.copyWith(color: p.warningFg))),
        if (_lib.notice != null) Padding(padding: const EdgeInsets.only(top: Space.s1), child: Text(_lib.notice!, key: const Key('sizeNotice'), style: t.caption.copyWith(color: p.textMuted))),
        if (_editing) _editor(context),
      ],
    );
  }

  Widget _chip(LabelSize s, bool selected, {bool saved = false}) => ChoiceChip(
        key: Key('size_${s.id}'),
        label: Text(saved ? s.name : s.name),
        avatar: saved ? const Icon(Icons.bookmark_rounded, size: 16) : null,
        selected: selected,
        onSelected: (_) {
          setState(() => _editing = false);
          widget.onChanged(s);
        },
      );

  /// A small outline of the label in its real proportions, with the size written in it.
  Widget _outline(BuildContext context, LabelSize s) {
    final p = context.palette;
    final ratio = (s.widthMm / s.heightMm).clamp(0.4, 4.0);
    return SizedBox(
      height: 52,
      width: 52 * ratio.clamp(1.0, 2.2),
      child: Center(
        child: AspectRatio(
          aspectRatio: ratio.toDouble(),
          child: Container(
            key: const Key('sizePreview'),
            decoration: BoxDecoration(border: Border.all(color: p.textSecondary, width: 1.5), borderRadius: BorderRadius.circular(3)),
            child: Center(child: FittedBox(child: Padding(padding: const EdgeInsets.all(2), child: Text('${LabelSizes.format(s.widthMm, _unit)} × ${LabelSizes.format(s.heightMm, _unit)}', style: context.type.caption.copyWith(color: p.textSecondary))))),
          ),
        ),
      ),
    );
  }

  Widget _field(String key, String label, TextEditingController c, {bool number = true}) => Expanded(
        child: Padding(
          padding: const EdgeInsets.only(right: Space.s2),
          child: TextField(
            key: Key(key),
            controller: c,
            keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
            inputFormatters: number ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))] : null,
            decoration: InputDecoration(labelText: label, isDense: true, suffixText: number ? (_unit == LengthUnit.mm ? 'mm' : 'in') : null),
            onChanged: (_) => _typedChanged(),
          ),
        ),
      );

  Widget _editor(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final problem = _problem;
    final editingSaved = _editingId != null;
    return Container(
      key: const Key('sizeEditor'),
      margin: const EdgeInsets.only(top: Space.s2),
      padding: const EdgeInsets.all(Space.s3),
      decoration: BoxDecoration(border: Border.all(color: p.textMuted.withValues(alpha: 0.4)), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(editingSaved ? 'Edit saved size'.tr : 'Custom size'.tr, style: t.subtitle.copyWith(color: p.textPrimary))),
          ChoiceChip(key: const Key('unit_mm'), label: Text('mm'.tr), selected: _unit == LengthUnit.mm, onSelected: (_) => _setUnit(LengthUnit.mm)),
          const SizedBox(width: Space.s1),
          ChoiceChip(key: const Key('unit_inch'), label: Text('inch'.tr), selected: _unit == LengthUnit.inch, onSelected: (_) => _setUnit(LengthUnit.inch)),
        ]),
        const SizedBox(height: Space.s2),
        Row(children: [_field('sizeWidth', 'Width', _w), _field('sizeHeight', 'Height', _h), _field('sizeGap', 'Gap', _gap)]),
        const SizedBox(height: Space.s1),
        if (problem != null) Text(problem, key: const Key('sizeError'), style: t.caption.copyWith(color: p.dangerFg)) else Text('Applied. Sizes are kept to 0.1 mm (1 in = 25.4 mm).'.tr, key: const Key('sizeOk'), style: t.caption.copyWith(color: p.textMuted)),
        const SizedBox(height: Space.s2),
        Row(children: [
          Expanded(child: TextField(key: const Key('sizeName'), controller: _name, maxLength: 40, decoration: InputDecoration(labelText: 'Name (to save it)'.tr, hintText: 'Shop sticker 2x1'.tr, isDense: true, counterText: ''), onChanged: (_) => setState(() => _saveError = null))),
        ]),
        if (_saveError != null) Text(_saveError!, key: const Key('sizeSaveError'), style: t.caption.copyWith(color: p.dangerFg)),
        const SizedBox(height: Space.s2),
        Row(children: [
          TextButton(key: const Key('sizeDone'), onPressed: problem != null ? null : () => setState(() => _editing = false), child: Text('Done'.tr)),
          const Spacer(),
          FilledButton.tonal(key: const Key('sizeSave'), onPressed: problem != null || _name.text.trim().isEmpty ? null : _saveSize, child: Text(editingSaved ? 'Save changes'.tr : 'Save size'.tr)),
        ]),
      ]),
    );
  }
}
