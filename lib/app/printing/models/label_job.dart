import 'package:solvexo_pos/app/printing/models/printer_profile.dart';

enum LabelBarcodeType { ean13, code128 }

/// One thing on a label, positioned in DOTS from the label's top-left corner (so the preview, the raster and the native commands agree).
sealed class LabelElement {
  const LabelElement(this.x, this.y);
  final int x;
  final int y;
}

class LabelText extends LabelElement {
  const LabelText(super.x, super.y, this.text, {this.heightDots = 24, this.bold = false, this.maxWidthDots});
  final String text;

  /// Cap height of the text in dots (≈ font size).
  final int heightDots;
  final bool bold;

  /// Longer text is cut (raster: ellipsis) so it never runs off the label.
  final int? maxWidthDots;
}

class LabelBarcode extends LabelElement {
  const LabelBarcode(super.x, super.y, this.value, {this.type = LabelBarcodeType.code128, this.heightDots = 60, this.moduleDots = 2, this.humanReadable = true});
  final String value;
  final LabelBarcodeType type;
  final int heightDots;

  /// Width of the narrowest bar in dots.
  final int moduleDots;
  final bool humanReadable;
}

/// One label design (any number of copies). Built by the label templates (P3) and by the wizard's test label.
class LabelJob {
  const LabelJob({required this.widthMm, required this.heightMm, required this.elements, this.copies = 1});
  final int widthMm;
  final int heightMm;
  final List<LabelElement> elements;
  final int copies;

  /// Text the printer's built-in fonts can't print (anything outside Latin-1, e.g. Urdu) — the job MUST go as raster or it would print wrong.
  bool get needsRaster => elements.any((e) => e is LabelText && e.text.runes.any((r) => r > 255));

  /// Barcode values are always native-safe ASCII; text is reduced to Latin-1 for native commands.
  static String latin1Safe(String s) => s.runes.map((r) => r < 32 || (r >= 127 && r < 160) ? ' ' : (r < 256 ? String.fromCharCode(r) : '?')).join();

  /// Does this job have to be raster on [p]? Raster is chosen by the profile, or forced by non-Latin text.
  bool rasterOn(PrinterProfile p) => p.mode == PrintMode.raster || needsRaster;
}
