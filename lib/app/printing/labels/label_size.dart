import 'package:solvexo_pos/app/printing/models/printer_profile.dart' show mmText;

/// The unit a size is SHOWN and typed in. Sizes are always stored in millimetres (0.1 mm precision); inches are converted exactly (1 in = 25.4 mm).
enum LengthUnit { mm, inch }

/// Rounds to 0.1 (the precision of every stored size).
double round1(double v) => (v * 10).round() / 10;

/// One label size: width × height and the gap between labels, in mm. The presets are built in; saved custom sizes carry a name the owner chose.
class LabelSize {
  const LabelSize({required this.id, required this.name, required this.widthMm, required this.heightMm, this.gapMm = 2, this.builtin = false});
  final String id;
  final String name;
  final double widthMm, heightMm, gapMm;

  /// A built-in preset (cannot be edited or deleted).
  final bool builtin;

  bool sameAs(double w, double h, double gap) => (widthMm - w).abs() < 0.05 && (heightMm - h).abs() < 0.05 && (gapMm - gap).abs() < 0.05;

  LabelSize copyWith({String? name, double? widthMm, double? heightMm, double? gapMm}) =>
      LabelSize(id: id, name: name ?? this.name, widthMm: widthMm ?? this.widthMm, heightMm: heightMm ?? this.heightMm, gapMm: gapMm ?? this.gapMm, builtin: builtin);

  /// "50.8 × 25.4 mm" / "2 × 1 in".
  String dimsText(LengthUnit u) => '${LabelSizes.format(widthMm, u)} × ${LabelSizes.format(heightMm, u)} ${u == LengthUnit.mm ? 'mm' : 'in'}';

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'widthMm': widthMm, 'heightMm': heightMm, 'gapMm': gapMm};

  /// Tolerant: a record without an id, a name or usable numbers is dropped (null).
  static LabelSize? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], name = j['name'], w = j['widthMm'], h = j['heightMm'];
    if (id is! String || id.isEmpty || name is! String || name.trim().isEmpty || w is! num || h is! num) return null;
    final g = j['gapMm'];
    return LabelSize(id: id, name: name.trim(), widthMm: round1(w.toDouble()), heightMm: round1(h.toDouble()), gapMm: round1(g is num ? g.toDouble() : 2));
  }
}

/// Presets, unit conversion and validation of label sizes. The ONE place every screen takes its sizes from.
class LabelSizes {
  LabelSizes._();

  static const minWidthMm = 10.0, minHeightMm = 10.0, maxHeightMm = 300.0, minGapMm = 0.0, maxGapMm = 10.0;

  /// The head width of a printer whose profile does not say (the POSPRO DT-150LP: 108 mm / 4 in).
  static const defaultHeadMm = 108.0;

  static const presets = <LabelSize>[
    LabelSize(id: 'p40x30', name: '40 × 30 mm', widthMm: 40, heightMm: 30, builtin: true),
    LabelSize(id: 'p50x30', name: '50 × 30 mm', widthMm: 50, heightMm: 30, builtin: true),
    LabelSize(id: 'p38x25', name: '38 × 25 mm', widthMm: 38, heightMm: 25, builtin: true),
    LabelSize(id: 'p50x25', name: '50 × 25 mm', widthMm: 50, heightMm: 25, builtin: true),
    LabelSize(id: 'p2x1in', name: '2 × 1 in', widthMm: 50.8, heightMm: 25.4, builtin: true),
    LabelSize(id: 'p4x2in', name: '4 × 2 in', widthMm: 101.6, heightMm: 50.8, builtin: true),
    LabelSize(id: 'p4x6in', name: '4 × 6 in', widthMm: 101.6, heightMm: 152.4, gapMm: 3, builtin: true),
  ];

  /// The size (preset first, then [saved]) with exactly these dimensions and gap, or null (= a custom size that is not saved).
  static LabelSize? match(double w, double h, double gap, List<LabelSize> saved) {
    for (final s in [...presets, ...saved]) {
      if (s.sameAs(w, h, gap)) return s;
    }
    return null;
  }

  /// A typed value in [u] → mm, rounded to 0.1 mm (2 in → 50.8, 1 in → 25.4, 1.25 in → 31.8).
  static double toMm(double v, LengthUnit u) => round1(u == LengthUnit.mm ? v : v * 25.4);
  static double fromMm(double mm, LengthUnit u) => u == LengthUnit.mm ? mm : mm / 25.4;

  /// How a mm value is shown in [u]: "50.8" / "2" / "1.25" (inches keep up to 3 decimals, no trailing zeros).
  static String format(double mm, LengthUnit u) {
    if (u == LengthUnit.mm) return mmText(mm);
    final s = (mm / 25.4).toStringAsFixed(3);
    return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
  }

  static String _range(double lo, double hi, LengthUnit u) => '${format(lo, u)}–${format(hi, u)} ${u == LengthUnit.mm ? 'mm' : 'in'}';

  /// null = valid; otherwise the reason in words (shown under the fields). A width can be at most [maxWidthMm] — the printer head.
  static String? validate({required double? widthMm, required double? heightMm, required double? gapMm, double maxWidthMm = defaultHeadMm, LengthUnit unit = LengthUnit.mm}) {
    if (widthMm == null) return 'Enter the label width.';
    if (widthMm < minWidthMm || widthMm > maxWidthMm) return 'Width must be ${_range(minWidthMm, maxWidthMm, unit)}${maxWidthMm == defaultHeadMm ? ' (the print head is ${format(maxWidthMm, unit)} ${unit == LengthUnit.mm ? 'mm' : 'in'} wide)' : ''}.';
    if (heightMm == null) return 'Enter the label height.';
    if (heightMm < minHeightMm || heightMm > maxHeightMm) return 'Height must be ${_range(minHeightMm, maxHeightMm, unit)}.';
    if (gapMm == null) return 'Enter the gap between labels (0 if there is none).';
    if (gapMm < minGapMm || gapMm > maxGapMm) return 'Gap must be ${_range(minGapMm, maxGapMm, unit)}.';
    return null;
  }
}
