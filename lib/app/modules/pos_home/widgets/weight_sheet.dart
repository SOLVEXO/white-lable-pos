import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/scale/scale_barcode.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/money.dart';

/// The last weights sold for one product (newest first, at most 3, no duplicates) — the quick chips in the Weight sheet.
class RecentWeights {
  RecentWeights._();
  static String _key(String id) => 'recent_weights_$id';

  static Future<List<int>> load(String id) async {
    try {
      final p = await SharedPreferences.getInstance();
      return (p.getStringList(_key(id)) ?? const []).map(int.tryParse).whereType<int>().where((g) => g > 0).take(3).toList();
    } catch (_) {
      return const [];
    }
  }

  static List<int> pushed(List<int> list, int grams) => [grams, ...list.where((g) => g != grams)].take(3).toList();

  static Future<void> record(String id, int grams) async {
    try {
      final p = await SharedPreferences.getInstance();
      final now = pushed(await load(id), grams);
      await p.setStringList(_key(id), now.map((g) => '$g').toList());
    } catch (_) {
      // best effort: the chips are a convenience
    }
  }
}

/// L7 — the weight of a weighed item at the counter. Returns grams, or null when cancelled.
/// A thin wrapper over [WeightEntrySheet] that knows the product (price per kg) and its recent weights.
class WeightSheet {
  WeightSheet._();

  static Future<int?> open(PosProductModel product, PosProductVariant variant, {int? initialGrams}) async {
    final recent = await RecentWeights.load(variant.variantId);
    final g = await AppBottomSheet.showGet<int>(
      WeightEntrySheet(
        heading: '@a0 · @a1 per kg'.trParams({'a0': product.name, 'a1': Money.format(variant.price)}),
        pricePerKg: variant.price,
        initialGrams: initialGrams,
        recentGrams: recent,
        confirmLabel: initialGrams == null ? 'Add to sale'.tr : 'Save'.tr,
      ),
      title: 'Weight'.tr,
    );
    if (g != null && g > 0) await RecentWeights.record(variant.variantId, g);
    return g;
  }

  /// The same sheet for a return / exchange: no price, capped at what can still come back.
  static Future<int?> openForReturn({required String heading, required int maxGrams, int? initialGrams}) => AppBottomSheet.showGet<int>(
    WeightEntrySheet(heading: heading, maxGrams: maxGrams, initialGrams: initialGrams, confirmLabel: 'Use this weight'.tr),
    title: 'Weight'.tr,
  );
}

enum _Mode { weight, amount }

/// The advanced weight entry: quick presets (tap sets, long-press / second tap adds), kg / g steppers, our own keypad with a kg ↔ g toggle,
/// "by amount" (Rs → weight, rounded to 1 g, with the exact resulting amount), a live "0.750 kg × Rs200.00/kg = Rs150.00" line, the last
/// weights for the product, and a "Read from scale" button that wakes up when a scale adapter exists. Numbers are always left-to-right.
class WeightEntrySheet extends StatefulWidget {
  const WeightEntrySheet({
    super.key,
    required this.heading,
    this.pricePerKg,
    this.maxGrams = defaultMaxGrams,
    this.initialGrams,
    this.recentGrams = const [],
    this.scale,
    this.confirmLabel,
  });

  /// 999 kg
  static const int defaultMaxGrams = 999000;
  static const int minGrams = 1; // 0.001 kg
  static const List<int> presets = [100, 250, 500, 1000, 2000, 5000];

  final String heading;

  /// Price per kg in major units; null hides the price line and the "By amount" mode (returns).
  final double? pricePerKg;
  final int maxGrams;
  final int? initialGrams;
  final List<int> recentGrams;

  /// Defaults to [ScaleHardwareHolder.current].
  final ScaleHardware? scale;
  final String? confirmLabel;

  @override
  State<WeightEntrySheet> createState() => _WeightEntrySheetState();
}

class _WeightEntrySheetState extends State<WeightEntrySheet> {
  _Mode _mode = _Mode.weight;
  bool _grams = false; // unit of the typed entry in weight mode
  String _entry = '';
  int _g = 0;
  int? _lastPreset;
  bool _atLimit = false;
  String? _scaleMsg;
  bool _reading = false;

  double? get _price => widget.pricePerKg != null && widget.pricePerKg! > 0 ? widget.pricePerKg : null;
  int get _max => widget.maxGrams.clamp(WeightEntrySheet.minGrams, WeightEntrySheet.defaultMaxGrams);
  ScaleHardware get _scale => widget.scale ?? ScaleHardwareHolder.current;

  @override
  void initState() {
    super.initState();
    if ((widget.initialGrams ?? 0) > 0) _setG(widget.initialGrams!.clamp(WeightEntrySheet.minGrams, _max));
  }

  // ── formatting ────────────────────────────────────────────────────────────────────────────────
  static String _kg(int g) => (g / 1000).toStringAsFixed(3);
  static String _trim(String s) => s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;

  String _entryFor(int g) {
    if (g <= 0) return '';
    if (_mode == _Mode.amount) return _trim(Money.round(_price! * g / 1000).toStringAsFixed(Money.exponent));
    return _grams ? '$g' : _trim(_kg(g));
  }

  String _unitLabel(int g) => g >= 1000 && g % 1000 == 0 ? '${g ~/ 1000} ${'kg'.tr}' : (g >= 1000 ? '${_trim(_kg(g))} ${'kg'.tr}' : '$g ${'g'.tr}');

  // ── state changes ─────────────────────────────────────────────────────────────────────────────
  void _setG(int g, {bool keepPreset = false}) {
    _g = g.clamp(0, _max);
    _atLimit = g >= _max;
    _entry = _entryFor(_g);
    if (!keepPreset) _lastPreset = null;
  }

  void _add(int delta) => setState(() {
    if (_g <= 0 && delta < 0) return;
    final next = _g + delta;
    _atLimit = next > _max;
    _setG(next < WeightEntrySheet.minGrams ? WeightEntrySheet.minGrams : next);
  });

  void _preset(int g, {required bool add}) => setState(() {
    if (add || _lastPreset == g) {
      final next = _g + g;
      _atLimit = next > _max;
      _setG(next, keepPreset: true);
    } else {
      _setG(g, keepPreset: true);
    }
    _lastPreset = g;
  });

  int _gramsOfEntry(String e) {
    final v = double.tryParse(e.endsWith('.') ? '${e}0' : e) ?? 0;
    if (_mode == _Mode.amount) return _price == null ? 0 : (v / _price! * 1000).round();
    return _grams ? v.round() : (v * 1000).round();
  }

  void _key(String k) => setState(() {
    var e = _entry;
    final amount = _mode == _Mode.amount;
    final decimals = amount ? Money.exponent : (_grams ? 0 : 3);
    if (k == '<') {
      e = e.isEmpty ? '' : e.substring(0, e.length - 1);
    } else if (k == '.') {
      if (decimals == 0 || e.contains('.')) return;
      e = e.isEmpty ? '0.' : '$e.';
    } else {
      if (e == '0') e = '';
      e += k;
      final dot = e.indexOf('.');
      if (dot >= 0 && e.length - dot - 1 > decimals) return;
      if ((dot < 0 ? e.length : dot) > 7) return;
    }
    final g = _gramsOfEntry(e);
    if (g > _max) {
      _atLimit = true;
      return;
    }
    _atLimit = false;
    _entry = e;
    _g = g;
    _lastPreset = null;
  });

  void _setMode(_Mode m) => setState(() {
    _mode = m;
    _entry = _entryFor(_g);
    _atLimit = false;
  });

  void _setUnit(bool grams) => setState(() {
    _grams = grams;
    _entry = _entryFor(_g);
  });

  Future<void> _readScale() async {
    setState(() {
      _reading = true;
      _scaleMsg = null;
    });
    final g = await stableWeight(_scale);
    if (!mounted) return;
    setState(() {
      _reading = false;
      if (g == null) {
        _scaleMsg = 'No stable reading from the scale.'.tr;
      } else {
        _setG(g);
      }
    });
  }

  // ── building ──────────────────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final price = _price;
    final g = _g;
    final total = price == null ? null : price * g / 1000;
    final live = g <= 0
        ? (_mode == _Mode.amount ? 'Enter the amount.'.tr : 'Enter the weight.'.tr)
        : total == null
        ? '@a0 kg'.trParams({'a0': _kg(g)})
        : '@a0 kg × @a1/kg = @a2'.trParams({'a0': _kg(g), 'a1': Money.format(price!), 'a2': Money.format(total)});
    final unit = _mode == _Mode.amount ? Money.currency : (_grams ? 'g'.tr : 'kg'.tr);
    final other = g <= 0
        ? ''
        : _mode == _Mode.amount
        ? '@a0 kg · exact @a1'.trParams({'a0': _kg(g), 'a1': Money.format(total ?? 0)})
        : (_grams ? '= @a0 kg'.trParams({'a0': _kg(g)}) : '= @a0 g'.trParams({'a0': '$g'}));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.heading, style: t.subtitle.copyWith(color: p.textPrimary)),
        const SizedBox(height: Space.s3),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // live line + the typed value
              Container(
                padding: const EdgeInsets.all(Space.s3),
                decoration: BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(Radii.md)),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: Text(_entry.isEmpty ? '0' : _entry, key: const Key('weightEntry'), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.amountXl.copyWith(color: _entry.isEmpty ? p.textMuted : p.textPrimary)),
                        ),
                        const SizedBox(width: Space.s2),
                        Text(unit, key: const Key('weightEntryUnit'), style: t.subtitle.copyWith(color: p.textSecondary)),
                      ],
                    ),
                    if (other.isNotEmpty) Text(other, key: const Key('weightOther'), style: t.caption.copyWith(color: p.textSecondary)),
                    const SizedBox(height: Space.s1),
                    Text(live, key: const Key('weightTotal'), textAlign: TextAlign.center, style: t.body.copyWith(color: p.textPrimary, fontWeight: FontWeight.w600)),
                    if (_atLimit)
                      Padding(
                        padding: const EdgeInsets.only(top: Space.s1),
                        child: Text('Maximum @a0 kg'.trParams({'a0': _trim(_kg(_max))}), key: const Key('weightLimit'), style: t.caption.copyWith(color: p.dangerFg)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: Space.s3),
              Row(
                children: [
                  if (price != null) ...[
                    Expanded(child: _Pick(key: const Key('wMode_weight'), label: 'By weight'.tr, selected: _mode == _Mode.weight, onTap: () => _setMode(_Mode.weight))),
                    const SizedBox(width: Space.s2),
                    Expanded(child: _Pick(key: const Key('wMode_amount'), label: 'By amount'.tr, selected: _mode == _Mode.amount, onTap: () => _setMode(_Mode.amount))),
                  ],
                  if (price != null && _mode == _Mode.weight) const SizedBox(width: Space.s4),
                  if (_mode == _Mode.weight) ...[
                    _Pick(key: const Key('weightUnit_kg'), label: 'kg'.tr, selected: !_grams, onTap: () => _setUnit(false), width: 64),
                    const SizedBox(width: Space.s2),
                    _Pick(key: const Key('weightUnit_g'), label: 'g'.tr, selected: _grams, onTap: () => _setUnit(true), width: 64),
                  ],
                ],
              ),
              const SizedBox(height: Space.s3),
              _label(context, 'Quick weights'.tr),
              Wrap(
                spacing: Space.s2,
                runSpacing: Space.s2,
                children: [
                  for (final w in WeightEntrySheet.presets)
                    _Chip(key: Key('wp_$w'), label: _unitLabel(w), selected: _lastPreset == w, onTap: () => _preset(w, add: false), onLongPress: () => _preset(w, add: true)),
                ],
              ),
              if (widget.recentGrams.isNotEmpty) ...[
                const SizedBox(height: Space.s3),
                _label(context, 'Recent'.tr),
                Wrap(spacing: Space.s2, runSpacing: Space.s2, children: [for (final w in widget.recentGrams.take(3)) _Chip(key: Key('wr_$w'), label: _unitLabel(w), onTap: () => setState(() => _setG(w)))]),
              ],
              const SizedBox(height: Space.s3),
              Row(children: [_step('ws_kg_minus1', '−1 ${'kg'.tr}', -1000), _step('ws_kg_plus1', '+1 ${'kg'.tr}', 1000)]),
              const SizedBox(height: Space.s2),
              Row(children: [_step('ws_g_minus100', '−100 ${'g'.tr}', -100), _step('ws_g_plus100', '+100 ${'g'.tr}', 100)]),
              const SizedBox(height: Space.s2),
              Row(children: [_step('ws_g_minus50', '−50 ${'g'.tr}', -50), _step('ws_g_plus50', '+50 ${'g'.tr}', 50)]),
              const SizedBox(height: Space.s3),
              _Keypad(onKey: _key, decimalEnabled: !(_mode == _Mode.weight && _grams) && !(_mode == _Mode.amount && Money.exponent == 0)),
            ],
          ),
        ),
        const SizedBox(height: Space.s3),
        AppButton(
          key: const Key('weightScale'),
          label: _reading ? 'Reading the scale…'.tr : 'Read from scale'.tr,
          icon: Icons.scale_rounded,
          variant: AppButtonVariant.secondary,
          onPressed: _scale.available && !_reading ? _readScale : null,
        ),
        if (_scaleMsg != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.s1),
            child: Text(_scaleMsg!, key: const Key('weightScaleMsg'), style: t.caption.copyWith(color: p.dangerFg)),
          ),
        const SizedBox(height: Space.s3),
        AppButton(key: const Key('weightAdd'), label: widget.confirmLabel ?? 'Add to sale'.tr, icon: Icons.check_rounded, onPressed: g >= WeightEntrySheet.minGrams ? () => Get.back(result: g) : null),
      ],
    );
  }

  Widget _label(BuildContext context, String s) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s1),
    child: Align(alignment: AlignmentDirectional.centerStart, child: Text(s, style: context.type.caption.copyWith(color: context.palette.textSecondary))),
  );

  Widget _step(String key, String label, int delta) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.s1),
      child: _Chip(key: Key(key), label: label, big: true, onTap: () => _add(delta)),
    ),
  );
}

/// A segmented choice (mode / unit).
class _Pick extends StatelessWidget {
  const _Pick({super.key, required this.label, required this.selected, required this.onTap, this.width});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double? width;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SizedBox(
      width: width,
      height: 48,
      child: Material(
        color: selected ? p.accentFill : p.fill,
        borderRadius: BorderRadius.circular(Radii.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.md),
          onTap: onTap,
          child: Center(child: Text(label, style: context.type.label.copyWith(color: selected ? p.onAccentFill : p.textPrimary))),
        ),
      ),
    );
  }
}

/// A tappable preset / recent / stepper chip with a 48 px minimum touch target.
class _Chip extends StatelessWidget {
  const _Chip({super.key, required this.label, required this.onTap, this.onLongPress, this.selected = false, this.big = false});
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool big;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: selected ? p.accentFill : p.fill,
      borderRadius: BorderRadius.circular(Radii.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.md),
        onTap: onTap,
        onLongPress: onLongPress,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: big ? 52 : 48, minWidth: 72),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.s3),
              child: Text(label, maxLines: 1, style: context.type.label.copyWith(color: selected ? p.onAccentFill : p.textPrimary)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Our own numeric keypad: 1–9, ".", 0, ⌫. Always left-to-right.
class _Keypad extends StatelessWidget {
  const _Keypad({required this.onKey, required this.decimalEnabled});
  final void Function(String) onKey;
  final bool decimalEnabled;

  @override
  Widget build(BuildContext context) {
    const rows = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      ['.', '0', '<'],
    ];
    final p = context.palette;
    return Column(
      children: [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s2),
            child: Row(
              children: [
                for (final k in r)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Space.s1),
                      child: SizedBox(
                        height: 56,
                        child: Material(
                          color: p.fill,
                          borderRadius: BorderRadius.circular(Radii.md),
                          child: InkWell(
                            key: Key(k == '.' ? 'wk_dot' : (k == '<' ? 'wk_back' : 'wk_$k')),
                            borderRadius: BorderRadius.circular(Radii.md),
                            onTap: k == '.' && !decimalEnabled ? null : () => onKey(k),
                            child: Center(
                              child: k == '<'
                                  ? Icon(Icons.backspace_outlined, color: p.textPrimary)
                                  : Text(k, style: context.type.title.copyWith(color: k == '.' && !decimalEnabled ? p.textMuted : p.textPrimary)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
