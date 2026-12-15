import 'package:solvexo_pos/app/printing/models/printer_profile.dart';

/// Print darkness ("density") as each label language counts it. The profile stores the value in THE LANGUAGE'S OWN scale, so what the owner
/// sets is exactly what the driver sends: TSPL `DENSITY 0–15`, ZPL `~SD 0–30`, CPCL `TONE 0–200` (0 = the printer's own setting, nothing sent).
/// Speed is sent by TSPL (`SPEED 1–6`) and ZPL (`^PR`); CPCL does not get one.
class LabelDensity {
  const LabelDensity({required this.min, required this.max, required this.defaultValue, required this.step, required this.command, this.supportsSpeed = true});
  final int min, max, defaultValue, step;

  /// The printer command this value ends up in (shown under the slider, and in docs/PRINTERS.md).
  final String command;
  final bool supportsSpeed;

  int get divisions => (max - min) ~/ step;

  static const tspl = LabelDensity(min: 0, max: 15, defaultValue: 8, step: 1, command: 'TSPL DENSITY 0–15');
  static const zpl = LabelDensity(min: 0, max: 30, defaultValue: 15, step: 1, command: 'ZPL ~SD 0–30');
  static const cpcl = LabelDensity(min: 0, max: 200, defaultValue: 0, step: 10, command: 'CPCL TONE 0–200 (0 = printer default)', supportsSpeed: false);

  /// null for ESC/POS (receipt printers have no label darkness setting).
  static LabelDensity? of(PrinterLanguage l) => switch (l) {
        PrinterLanguage.tspl => tspl,
        PrinterLanguage.zpl => zpl,
        PrinterLanguage.cpcl => cpcl,
        PrinterLanguage.escpos => null,
      };

  int clampValue(int v) => v.clamp(min, max);
}
