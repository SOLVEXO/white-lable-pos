import 'dart:convert';

import 'package:solvexo_pos/app/printing/models/label_density.dart';

/// What a printer is used for on this device.
enum PrinterRole { receipt, label, kitchen }

/// HOW the bytes reach the printer (the transport layer).
enum PrinterRoute { network, bluetoothClassic, ble, usb, systemPrint, vendorSdk }

/// WHAT the printer understands (the driver layer).
enum PrinterLanguage { escpos, tspl, zpl, cpcl }

/// Native = the language's own text/barcode commands. Raster = the job is drawn as a 1-bit bitmap and sent with the language's image
/// command (compatibility default for labels and any non-Latin text).
enum PrintMode { native, raster }

/// Where a label printer puts the stock under its print head: [left] = the label starts at the head's left edge (x = 0 is the label's left edge),
/// [centred] = the firmware centres the SIZE width on the head (DT-150LP): a label of width W starts (head − W) / 2 from the head's left edge.
enum MediaAlignment { left, centred }

/// Millimetres for a printer command or a label: whole numbers stay whole ("50"), fractions keep their tenths ("50.8"), never "50.0".
String mmText(num v) {
  final r = (v * 10).round() / 10;
  return r == r.roundToDouble() ? '${r.round()}' : '$r';
}

T _enumByName<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

/// One printer as set up on THIS device. Stored locally; several per device (e.g. a receipt printer and a label printer).
/// How far a label printer's print position may be moved (mm). X is wide because some printers place the stock far from the print origin.
const double offsetLimitXmm = 30, offsetLimitYmm = 10;

class PrinterProfile {
  const PrinterProfile({
    required this.id,
    required this.name,
    this.role = PrinterRole.receipt,
    this.route = PrinterRoute.bluetoothClassic,
    this.address = '',
    this.language = PrinterLanguage.escpos,
    this.mode = PrintMode.native,
    this.widthMm = 80,
    this.heightMm = 0,
    this.dpi = 203,
    this.gapMm = 2,
    this.offsetXmm = 0,
    this.offsetYmm = 0,
    this.direction = 1,
    this.headWidthMm = 108,
    this.mediaAlignment = MediaAlignment.left,
    this.blackMark = false,
    this.cutter = true,
    this.drawerKick = false,
    this.copies = 1,
    int? darkness,
    this.speed = 4,
    this.codePage = 'CP437',
    this.presetId,
    this.invertImage = false,
  }) : darkness = darkness ?? (language == PrinterLanguage.zpl ? 15 : (language == PrinterLanguage.cpcl ? 0 : 8));

  final String id;
  final String name;
  final PrinterRole role;
  final PrinterRoute route;

  /// MAC / BLE id / `ip:port` / USB id — meaning depends on [route]. Empty for system print.
  final String address;
  final PrinterLanguage language;
  final PrintMode mode;

  /// Paper (receipt) or label width in mm (tenths allowed: a 2″ label is 50.8 mm).
  final double widthMm;

  /// Label height in mm; 0 = continuous paper (receipts).
  final double heightMm;
  final int dpi;

  /// Gap between labels (mm). With [blackMark] the sensor looks for a black mark instead of a gap.
  final double gapMm;

  /// Label printers: where the print lands on the label, in mm (+X = right, +Y = down). Fixes a label that prints too high/low or too far
  /// left/right without touching the design; applied to the job before it is encoded (every language, native and raster).
  final double offsetXmm, offsetYmm;

  /// The widest paper/label this printer's head can print, in mm (the POSPRO DT-150LP: 108). A label size wider than this is refused.
  final double headWidthMm;
  final MediaAlignment mediaAlignment;

  /// TSPL `DIRECTION` 0 or 1: which way the label is printed (1 = normal for most heads; 0 = turned 180°).
  final int direction;
  final bool blackMark;
  final bool cutter;
  final bool drawerKick;
  final int copies;

  /// Labels: print darkness in the LANGUAGE'S OWN scale (TSPL 0–15, ZPL 0–30, CPCL 0–200: see [LabelDensity]) and speed 1–6.
  final int darkness;
  final int speed;
  final String codePage;
  final String? presetId;

  /// Flips the black/white polarity of image (raster) output relative to what the language's driver assumes. A safety valve: if a printer
  /// turns out to want the opposite of the spec (TSPL BITMAP in particular), the user fixes it in settings, not in code.
  final bool invertImage;

  bool get isLabel => role == PrinterRole.label;

  /// Dots across the paper/label.
  int get widthDots => (widthMm * dpi / 25.4).round();
  int get heightDots => (heightMm * dpi / 25.4).round();

  PrinterProfile copyWith({
    String? name,
    PrinterRole? role,
    PrinterRoute? route,
    String? address,
    PrinterLanguage? language,
    PrintMode? mode,
    double? widthMm,
    double? heightMm,
    int? dpi,
    double? gapMm,
    double? offsetXmm,
    double? offsetYmm,
    int? direction,
    double? headWidthMm,
    MediaAlignment? mediaAlignment,
    bool? blackMark,
    bool? cutter,
    bool? drawerKick,
    int? copies,
    int? darkness,
    int? speed,
    String? codePage,
    String? presetId,
    bool? invertImage,
  }) =>
      PrinterProfile(
        id: id,
        name: name ?? this.name,
        role: role ?? this.role,
        route: route ?? this.route,
        address: address ?? this.address,
        language: language ?? this.language,
        mode: mode ?? this.mode,
        widthMm: widthMm ?? this.widthMm,
        heightMm: heightMm ?? this.heightMm,
        dpi: dpi ?? this.dpi,
        gapMm: gapMm ?? this.gapMm,
        offsetXmm: offsetXmm ?? this.offsetXmm,
        offsetYmm: offsetYmm ?? this.offsetYmm,
        direction: direction ?? this.direction,
        headWidthMm: headWidthMm ?? this.headWidthMm,
        mediaAlignment: mediaAlignment ?? this.mediaAlignment,
        blackMark: blackMark ?? this.blackMark,
        cutter: cutter ?? this.cutter,
        drawerKick: drawerKick ?? this.drawerKick,
        copies: copies ?? this.copies,
        // each language counts darkness on its own scale: a language change without an explicit value goes back to that language's default
        darkness: darkness ?? (language != null && language != this.language ? (LabelDensity.of(language)?.defaultValue ?? 8) : this.darkness),
        speed: speed ?? this.speed,
        codePage: codePage ?? this.codePage,
        presetId: presetId ?? this.presetId,
        invertImage: invertImage ?? this.invertImage,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'role': role.name,
        'route': route.name,
        'address': address,
        'language': language.name,
        'mode': mode.name,
        'widthMm': widthMm,
        'heightMm': heightMm,
        'dpi': dpi,
        'gapMm': gapMm,
        'offsetXmm': offsetXmm,
        'offsetYmm': offsetYmm,
        'direction': direction,
        'headWidthMm': headWidthMm,
        'mediaAlignment': mediaAlignment.name,
        'blackMark': blackMark,
        'cutter': cutter,
        'drawerKick': drawerKick,
        'copies': copies,
        'darkness': darkness,
        'speed': speed,
        'codePage': codePage,
        if (presetId != null) 'presetId': presetId,
        'invertImage': invertImage,
      };

  /// Tolerant: unknown/missing fields fall back to defaults; a record without an id is rejected (null).
  static PrinterProfile? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'];
    if (id is! String || id.isEmpty) return null;
    int i(String k, int d, int lo, int hi) => ((j[k] is num ? (j[k] as num).toInt() : d)).clamp(lo, hi);
    double mm(String k, double d, double lo, double hi) => ((j[k] is num ? (j[k] as num).toDouble() : d)).clamp(lo, hi).toDouble();
    return PrinterProfile(
      id: id,
      name: (j['name'] as String?) ?? 'Printer',
      role: _enumByName(PrinterRole.values, j['role'], PrinterRole.receipt),
      route: _enumByName(PrinterRoute.values, j['route'], PrinterRoute.bluetoothClassic),
      address: (j['address'] as String?) ?? '',
      language: _enumByName(PrinterLanguage.values, j['language'], PrinterLanguage.escpos),
      mode: _enumByName(PrintMode.values, j['mode'], _enumByName(PrinterRole.values, j['role'], PrinterRole.receipt) == PrinterRole.label ? PrintMode.raster : PrintMode.native),
      widthMm: mm('widthMm', 80, 20, 300),
      heightMm: mm('heightMm', 0, 0, 500),
      dpi: (j['dpi'] == 300) ? 300 : 203,
      gapMm: mm('gapMm', 2, 0, 20),
      offsetXmm: mm('offsetXmm', 0, -offsetLimitXmm, offsetLimitXmm),
      offsetYmm: mm('offsetYmm', 0, -offsetLimitYmm, offsetLimitYmm),
      direction: j['direction'] == 0 ? 0 : 1,
      headWidthMm: mm('headWidthMm', 108, 20, 300),
      mediaAlignment: _enumByName(MediaAlignment.values, j['mediaAlignment'], MediaAlignment.left),
      blackMark: j['blackMark'] == true,
      cutter: j['cutter'] != false,
      drawerKick: j['drawerKick'] == true,
      copies: i('copies', 1, 1, 99),
      darkness: _darknessFrom(j),
      speed: i('speed', 4, 1, 6),
      codePage: (j['codePage'] as String?) ?? 'CP437',
      presetId: j['presetId'] as String?,
      invertImage: j['invertImage'] == true,
    );
  }

  static int _darknessFrom(Map j) {
    final lang = _enumByName(PrinterLanguage.values, j['language'], PrinterLanguage.escpos);
    final d = LabelDensity.of(lang) ?? LabelDensity.tspl;
    final v = j['darkness'];
    return v is num ? d.clampValue(v.toInt()) : d.defaultValue;
  }

  static String encodeList(List<PrinterProfile> l) => jsonEncode([for (final p in l) p.toJson()]);
  static List<PrinterProfile> decodeList(String? s) {
    if (s == null || s.isEmpty) return [];
    try {
      final d = jsonDecode(s);
      if (d is! List) return [];
      return [for (final e in d) if (fromJson(e) != null) fromJson(e)!];
    } catch (_) {
      return [];
    }
  }
}
