import 'package:get/get.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import '../tokens/tokens.dart';
import 'quantity_stepper.dart';
import '../../../utils/qty_format.dart';

/// Quantity entry for a weighed (kg) item: type a weight (up to 3 decimals) or step it by 0.1 kg; a kg / g toggle lets the person
/// type grams instead. The value is always kg and always exact to 3 decimals (0.1 + 0.2 = 0.3, never 0.30000000000000004).
/// Unit items keep the whole-number [QuantityStepper] — use [QtyInput] to pick between the two.
class DecimalQtyInput extends StatefulWidget {
  const DecimalQtyInput({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max,
    this.step = 0.1,
    this.compact = false,
  });

  /// kg
  final num value;
  final ValueChanged<num> onChanged;
  final num min;
  final num? max;

  /// kg per − / + tap
  final num step;
  final bool compact;

  /// Parses what was typed: kg ("0.75") or grams ("750") → kg, exact to 3 decimals. Null when empty / not a number / more than 3 kg
  /// decimals (grams take none).
  static num? parseKg(String text, {required bool grams}) {
    final t = text.trim();
    if (t.isEmpty || t == '.') return null;
    final n = num.tryParse(t);
    if (n == null || n < 0) return null;
    if (grams) {
      if (t.contains('.')) return null;
      return n / 1000;
    }
    final dot = t.indexOf('.');
    if (dot >= 0 && t.length - dot - 1 > 3) return null;
    return (n * 1000).round() / 1000;
  }

  @override
  State<DecimalQtyInput> createState() => _DecimalQtyInputState();
}

class _DecimalQtyInputState extends State<DecimalQtyInput> {
  late final TextEditingController _text = TextEditingController(
    text: _show(widget.value),
  );
  final FocusNode _focus = FocusNode();
  bool _grams = false;

  @override
  void initState() {
    super.initState();
    // tapping into the field selects what is there, so typing a weight replaces the "0" instead of landing next to it
    _focus.addListener(() {
      if (_focus.hasFocus) _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    });
  }

  String _show(num kg) {
    if (_grams) return '${(kg * 1000).round()}';
    if (kg == 0) return '0';
    return formatQty(kg); // 0.75 → "0.75", 2 → "2"
  }

  num _clamp(num v) {
    var x = v;
    if (widget.max != null && x > widget.max!) x = widget.max!;
    if (x < widget.min) x = widget.min;
    return x;
  }

  @override
  void didUpdateWidget(DecimalQtyInput old) {
    super.didUpdateWidget(old);
    // an outside change (a scan, a reload) is shown; what the person is typing right now is left alone
    final typed = DecimalQtyInput.parseKg(_text.text, grams: _grams);
    if (widget.value != old.value && typed != widget.value) {
      _text.value = TextEditingValue(
        text: _show(widget.value),
        selection: TextSelection.collapsed(offset: _show(widget.value).length),
      );
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _step(num by) {
    final v = _clamp(addQty(widget.value, by));
    widget.onChanged(v);
    _text.text = _show(v);
  }

  void _typed(String s) {
    final v = DecimalQtyInput.parseKg(s, grams: _grams);
    if (v == null && s.trim().isNotEmpty && s.trim() != '.') {
      return; // not a quantity (e.g. a 4th decimal): the last good value stands
    }
    widget.onChanged(v == null ? 0 : _clamp(v));
  }

  void _toggle(bool grams) {
    if (grams == _grams) {
      return;
    }
    setState(() => _grams = grams);
    _text.text = _show(widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final canDec = widget.value > widget.min;
    final canInc = widget.max == null || widget.value < widget.max!;
    final visual = widget.compact ? 32.0 : 40.0;
    return Semantics(
      label: 'Quantity'.tr,
      value: formatQty(widget.value, unit: 'kg'),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.fill,
          borderRadius: Radii.rFull,
          border: Border.all(color: p.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Btn(
              key: const Key('decQtyMinus'),
              icon: Icons.remove_rounded,
              enabled: canDec,
              visual: visual,
              onTap: () => _step(-widget.step),
            ),
            SizedBox(
              width: 72,
              child: TextField(
                key: const Key('decQtyField'),
                controller: _text,
                focusNode: _focus,
                textAlign: TextAlign.center,
                keyboardType: TextInputType.numberWithOptions(decimal: !_grams),
                inputFormatters: [
                  // kg: digits with one dot and at most 3 decimals; g: whole digits only
                  _RejectUnless(
                    _grams
                        ? RegExp(r'^\d{0,7}$')
                        : RegExp(r'^\d{0,6}(\.\d{0,3})?$'),
                  ),
                  // "00.6" → "0.6", "06" → "6": a typed number never keeps stray leading zeros
                  const _NoLeadingZeros(),
                ],
                onChanged: _typed,
                onTapOutside: (_) => _focus.unfocus(),
                onEditingComplete: () {
                  _text.text = _show(widget.value);
                  _focus.unfocus();
                },
                style: context.type.amountMd.copyWith(
                  color: p.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 8),
                ),
              ),
            ),
            _UnitToggle(grams: _grams, onChanged: _toggle),
            _Btn(
              key: const Key('decQtyPlus'),
              icon: Icons.add_rounded,
              enabled: canInc,
              visual: visual,
              onTap: () => _step(widget.step),
              accent: true,
            ),
          ],
        ),
      ),
    );
  }
}

class _NoLeadingZeros extends TextInputFormatter {
  const _NoLeadingZeros();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final t = newValue.text;
    final fixed = t.replaceFirstMapped(RegExp(r'^0+(?=\d)'), (m) => '');
    if (fixed == t) return newValue;
    final removed = t.length - fixed.length;
    final off = (newValue.selection.baseOffset - removed).clamp(0, fixed.length);
    return TextEditingValue(text: fixed, selection: TextSelection.collapsed(offset: off));
  }
}

/// Keeps the text only while the WHOLE of it fits [pattern]; otherwise the previous text stays (a 4th decimal is simply not typed).
/// (`FilteringTextInputFormatter.allow` would strip the whole text instead, because an anchored pattern matches no part of it.)
class _RejectUnless extends TextInputFormatter {
  const _RejectUnless(this.pattern);
  final RegExp pattern;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => pattern.hasMatch(newValue.text) ? newValue : oldValue;
}

class _UnitToggle extends StatelessWidget {
  const _UnitToggle({required this.grams, required this.onChanged});
  final bool grams;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget seg(String label, bool g, Key k) => GestureDetector(
      key: k,
      behavior: HitTestBehavior.opaque,
      onTap: () => onChanged(g),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: 28,
          minHeight: Space.minTouch,
        ),
        child: Center(
          child: Text(
            label,
            style: context.type.caption.copyWith(
              color: grams == g ? p.accent : p.textMuted,
              fontWeight: grams == g ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        seg('kg', false, const Key('decQtyKg')),
        seg('g', true, const Key('decQtyG')),
      ],
    );
  }
}

class _Btn extends StatelessWidget {
  const _Btn({
    super.key,
    required this.icon,
    required this.enabled,
    required this.visual,
    required this.onTap,
    this.accent = false,
  });
  final IconData icon;
  final bool enabled;
  final double visual;
  final VoidCallback onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled
          ? () {
              HapticFeedback.selectionClick();
              onTap();
            }
          : null,
      child: SizedBox(
        width: Space.minTouch,
        height: Space.minTouch,
        child: Center(
          child: Container(
            width: visual,
            height: visual,
            decoration: BoxDecoration(
              color: enabled && accent ? p.accent : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              size: 20,
              color: !enabled
                  ? p.textMuted.withValues(alpha: 0.5)
                  : (accent ? p.onAccent : p.textPrimary),
            ),
          ),
        ),
      ),
    );
  }
}

/// One entry control for any item: a kg item ([weighed]) gets the decimal input, a unit item keeps the whole-number stepper.
/// The value is a `num` either way, so a controller holds one quantity type and never rounds a kg quantity to a whole.
class QtyInput extends StatelessWidget {
  const QtyInput({
    super.key,
    required this.weighed,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max,
    this.compact = false,
  });
  final bool weighed;
  final num value;
  final ValueChanged<num> onChanged;
  final num min;
  final num? max;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (weighed) {
      return DecimalQtyInput(
        value: value,
        onChanged: onChanged,
        min: min,
        max: max,
        compact: compact,
      );
    }
    return QuantityStepper(
      value: value.round(),
      onChanged: onChanged,
      min: min.ceil(),
      max: max?.floor(),
      compact: compact,
    );
  }
}
