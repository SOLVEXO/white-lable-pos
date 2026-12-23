import 'package:get/get.dart';
import 'package:flutter/material.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// Where the print lands on the label of a LABEL printer: X/Y offset in 0.5 mm steps (+X right, +Y down) and, for TSPL, the print direction.
/// The caller puts "Print test label" right below, so a change can be checked on one label.
class LabelPositionControls extends StatelessWidget {
  const LabelPositionControls({super.key, required this.language, required this.offsetX, required this.offsetY, required this.direction, required this.onX, required this.onY, required this.onDirection});
  final PrinterLanguage language;
  final double offsetX, offsetY;
  final int direction;
  final ValueChanged<double> onX, onY;
  final ValueChanged<int> onDirection;

  static const double step = 0.5;

  Widget _row(BuildContext context, String name, String keyName, double v, double limit, ValueChanged<double> on) {
    final p = context.palette;
    final t = context.type;
    final shown = '${v > 0 ? '+' : ''}${mmText(v)} mm';
    return Row(children: [
      Expanded(child: Text(name, style: t.label.copyWith(color: p.textPrimary))),
      IconButton(key: Key('${keyName}Minus'), onPressed: v <= -limit ? null : () => on((v - step).clamp(-limit, limit).toDouble()), icon: const Icon(Icons.remove_circle_outline_rounded)),
      SizedBox(width: 72, child: Text(shown, key: Key('${keyName}Value'), textAlign: TextAlign.center, style: t.subtitle.copyWith(color: p.textPrimary))),
      IconButton(key: Key('${keyName}Plus'), onPressed: v >= limit ? null : () => on((v + step).clamp(-limit, limit).toDouble()), icon: const Icon(Icons.add_circle_outline_rounded)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text('Print position'.tr, style: t.label.copyWith(color: p.textPrimary))),
        TextButton(key: const Key('positionReset'), onPressed: offsetX == 0 && offsetY == 0 ? null : () {
          onX(0);
          onY(0);
        }, child: Text('Reset'.tr)),
      ]),
      _row(context, 'Left / right (X)', 'offsetX', offsetX, offsetLimitXmm, onX),
      _row(context, 'Up / down (Y)', 'offsetY', offsetY, offsetLimitYmm, onY),
      Text('Moves the whole print on the label: + is right / down. Use it when the border of the test label is cut off on one side.'.tr, style: t.caption.copyWith(color: p.textSecondary)),
      if (language == PrinterLanguage.tspl) ...[
        const SizedBox(height: Space.s2),
        Text('Direction'.tr, style: t.label.copyWith(color: p.textPrimary)),
        const SizedBox(height: Space.s1),
        Wrap(spacing: Space.s2, children: [
          ChoiceChip(key: const Key('direction_1'), label: Text('1 (default)'.tr), selected: direction != 0, onSelected: (_) => onDirection(1)),
          ChoiceChip(key: const Key('direction_0'), label: Text('0 (turned 180°)'.tr), selected: direction == 0, onSelected: (_) => onDirection(0)),
        ]),
        Text('Pick 0 if the whole label comes out upside down.'.tr, style: t.caption.copyWith(color: p.textSecondary)),
      ],
    ]);
  }
}
