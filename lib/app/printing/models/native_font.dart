/// The printer's own built-in text fonts (TSPL numbering; a fixed-pitch cell each, scaled by a whole number). ONE table used by the TSPL
/// driver (which font it asks for), the label layout (where long text is cut) and the native preview (how the text is drawn), so the preview
/// shows what the printer prints. ZPL and CPCL use their own scalable fonts: for them the same table is a close approximation.
class NativeFont {
  const NativeFont(this.id, this.cellW, this.cellH, this.mult);
  final int id;

  /// One character cell at multiplier 1, in dots.
  final int cellW, cellH;
  final int mult;

  int get charW => cellW * mult;
  int get charH => cellH * mult;

  static const _table = [(1, 8, 12), (2, 12, 20), (3, 16, 24), (4, 24, 32), (5, 32, 48)];

  /// The font closest below the wanted height, then whole-number scaling for bigger text.
  static NativeFont pick(int heightDots) {
    var pick = _table.first;
    for (final f in _table) {
      if (f.$3 <= heightDots + 2) pick = f;
    }
    final m = (heightDots / pick.$3).round().clamp(1, 10);
    return NativeFont(pick.$1, pick.$2, pick.$3, m);
  }

  /// How many characters fit [maxWidthDots].
  int charsIn(int maxWidthDots) => maxWidthDots ~/ charW;
}
