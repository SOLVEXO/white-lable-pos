import 'package:get/get.dart';
import 'package:flutter/material.dart';
import 'package:solvexo_pos/app/printing/models/label_density.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// Darkness (and, where the driver sends one, speed) of a LABEL printer, in the language's own scale, with the printer command it ends up in
/// and a way back to the preset's default. Shared by the add-printer wizard and the printer settings sheet; the caller puts its
/// "Print test label" button right below.
class LabelDensityControls extends StatelessWidget {
  const LabelDensityControls({super.key, required this.language, required this.darkness, required this.speed, required this.defaultDarkness, required this.defaultSpeed, required this.onDarkness, required this.onSpeed});
  final PrinterLanguage language;
  final int darkness, speed, defaultDarkness, defaultSpeed;
  final ValueChanged<int> onDarkness, onSpeed;

  @override
  Widget build(BuildContext context) {
    final d = LabelDensity.of(language);
    if (d == null) return const SizedBox.shrink();
    final p = context.palette;
    final t = context.type;
    final v = d.clampValue(darkness);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Expanded(child: Text('Darkness'.tr, style: t.label.copyWith(color: p.textPrimary))),
          Text('$v', key: const Key('darknessValue'), style: t.subtitle.copyWith(color: p.textPrimary)),
          TextButton(key: const Key('darknessReset'), onPressed: v == defaultDarkness && speed == defaultSpeed ? null : () {
            onDarkness(defaultDarkness);
            onSpeed(defaultSpeed);
          }, child: Text('Preset default'.tr)),
        ]),
        Slider(
          key: const Key('darknessSlider'),
          min: d.min.toDouble(),
          max: d.max.toDouble(),
          divisions: d.divisions,
          value: v.toDouble(),
          label: '$v',
          onChanged: (x) => onDarkness(d.clampValue(x.round())),
        ),
        Text('@a0. Lighter prints are crisper on small barcodes; darker is easier to read on poor labels. Print the test label after changing it.'.trParams({'a0': d.command}), key: const Key('darknessNote'), style: t.caption.copyWith(color: p.textSecondary)),
        if (d.supportsSpeed) ...[
          const SizedBox(height: Space.s2),
          Text('Speed'.tr, style: t.label.copyWith(color: p.textPrimary)),
          const SizedBox(height: Space.s1),
          Wrap(spacing: Space.s2, children: [
            for (var s = 1; s <= 6; s++)
              ChoiceChip(key: Key('speed_$s'), label: Text('$s'), selected: speed == s, onSelected: (_) => onSpeed(s)),
          ]),
          Text('1 = slowest and most precise, 6 = fastest.'.tr, style: t.caption.copyWith(color: p.textSecondary)),
        ],
      ],
    );
  }
}
