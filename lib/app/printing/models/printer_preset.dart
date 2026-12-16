import 'package:solvexo_pos/app/printing/models/printer_profile.dart';

/// A starting point for a printer profile — DATA, not code: [PrinterPresets.all] is a plain list that can later be fed from a remote
/// config without touching the drivers. Every preset is [untested] until it has been verified on real hardware (docs/PRINTERS.md).
class PrinterPreset {
  const PrinterPreset({
    required this.id,
    required this.name,
    required this.role,
    required this.language,
    required this.widthMm,
    this.heightMm = 0,
    this.dpi = 203,
    this.mode = PrintMode.native,
    this.cutter = false,
    this.gapMm = 2,
    this.note = '',
    this.untested = true,
    this.invertImage = false,
    this.darkness,
    this.speed,
    this.headWidthMm = 108,
    this.mediaAlignment = MediaAlignment.left,
    this.offsetXmm = 0,
    this.offsetYmm = 0,
  });

  final String id;
  final String name;
  final PrinterRole role;
  final PrinterLanguage language;
  final double widthMm;
  final double heightMm;
  final int dpi;
  final PrintMode mode;
  final bool cutter;
  final double gapMm;
  final String note;
  final bool untested;

  /// The preset's default darkness / speed (null = the language's default). Darkness is in the language's own scale (see [LabelDensity]).
  final int? darkness, speed;

  /// The widest label the printer head can print (mm).
  final double headWidthMm;

  /// Where this printer needs the print moved on its stock (mm, + right / down): a measured value, 0 when the printer lands the print where it should.
  final double offsetXmm, offsetYmm;

  /// Where the printer's firmware puts the stock under the head (see [MediaAlignment]).
  final MediaAlignment mediaAlignment;

  /// Default image polarity flip for this preset (false = the driver's spec-based polarity).
  final bool invertImage;

  /// A new profile from this preset (the wizard adds the route + address).
  PrinterProfile toProfile({required String id, required String name, PrinterRoute route = PrinterRoute.network, String address = ''}) => PrinterProfile(
        id: id,
        name: name,
        role: role,
        route: route,
        address: address,
        language: language,
        mode: mode,
        widthMm: widthMm,
        heightMm: heightMm,
        dpi: dpi,
        gapMm: gapMm,
        cutter: cutter,
        presetId: this.id,
        invertImage: invertImage,
        darkness: darkness,
        speed: speed ?? 4,
        headWidthMm: headWidthMm,
        mediaAlignment: mediaAlignment,
        offsetXmm: offsetXmm,
        offsetYmm: offsetYmm,
      );
}

class PrinterPresets {
  PrinterPresets._();

  static const all = <PrinterPreset>[
    PrinterPreset(id: 'generic_escpos_80', name: 'Generic ESC/POS 80 mm', role: PrinterRole.receipt, language: PrinterLanguage.escpos, widthMm: 80, cutter: true),
    PrinterPreset(id: 'generic_escpos_58', name: 'Generic ESC/POS 58 mm', role: PrinterRole.receipt, language: PrinterLanguage.escpos, widthMm: 58),
    PrinterPreset(id: 'epson_tm', name: 'Epson TM series (80 mm)', role: PrinterRole.receipt, language: PrinterLanguage.escpos, widthMm: 80, cutter: true, note: 'TM-T20/T82/T88 and similar.'),
    PrinterPreset(id: 'xprinter_receipt', name: 'Xprinter receipt (80 mm)', role: PrinterRole.receipt, language: PrinterLanguage.escpos, widthMm: 80, cutter: true),
    PrinterPreset(id: 'pospro_receipt', name: 'POSPRO receipt (ESC/POS)', role: PrinterRole.receipt, language: PrinterLanguage.escpos, widthMm: 80, cutter: true),
    PrinterPreset(
        id: 'xprinter_label', name: 'Xprinter label (TSPL)', role: PrinterRole.label, language: PrinterLanguage.tspl, widthMm: 50, heightMm: 30, mode: PrintMode.raster, note: 'XP-365B / 420B and similar.'),
    PrinterPreset(
        id: 'pospro_label',
        name: 'POSPRO label (TSPL)',
        role: PrinterRole.label,
        language: PrinterLanguage.tspl,
        widthMm: 50.8,
        heightMm: 25.4,
        gapMm: 2,
        mode: PrintMode.raster,
        darkness: 8,
        headWidthMm: 108,
        mediaAlignment: MediaAlignment.centred,
        offsetXmm: -3.5,
        untested: false,
        note: 'DT-150LP (verified on a real unit): the firmware centres the SIZE on the 108 mm head; this unit\'s roll sits ~3.6 mm left of centre, so X is −3.5 mm. Other units may differ: run the ruler. DT-150LP: 108 mm (4 in) print head, labels up to 108 mm wide. Starts at 2 in × 1 in stickers (50.8 × 25.4 mm, 2 mm gap): change the size in the next step for other stock.'),
    PrinterPreset(id: 'tsc', name: 'TSC (TSPL)', role: PrinterRole.label, language: PrinterLanguage.tspl, widthMm: 50, heightMm: 30, mode: PrintMode.raster, note: 'TE200/TTP-244 and similar.'),
    PrinterPreset(id: 'zebra', name: 'Zebra (ZPL)', role: PrinterRole.label, language: PrinterLanguage.zpl, widthMm: 50, heightMm: 30, mode: PrintMode.raster, note: 'GK420/ZD220 and similar.'),
    PrinterPreset(id: 'cpcl_portable', name: 'Generic CPCL portable', role: PrinterRole.label, language: PrinterLanguage.cpcl, widthMm: 50, heightMm: 30, mode: PrintMode.raster),
  ];

  static PrinterPreset? byId(String? id) {
    for (final p in all) {
      if (p.id == id) return p;
    }
    return null;
  }

  static List<PrinterPreset> forRole(PrinterRole role) =>
      [for (final p in all) if (role == PrinterRole.label ? p.role == PrinterRole.label : p.role == PrinterRole.receipt) p];
}
