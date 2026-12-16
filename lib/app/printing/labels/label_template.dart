import 'dart:convert';

import 'package:solvexo_pos/app/data/models/pos/pos_inventory_models.dart';
import 'package:solvexo_pos/app/printing/labels/label_size.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart' show mmText;

/// One label design of a store (synced to every till through `store/label-templates`; kept on the device too, so printing works offline).
/// The design only chooses WHAT goes on the label; where it goes is [LabelLayout] (the same code draws the preview and the print).
class LabelTemplate {
  const LabelTemplate({
    required this.id,
    required this.name,
    this.widthMm = 50,
    this.heightMm = 30,
    this.barcodeType = LabelBarcodeType.ean13,
    this.showStoreName = true,
    this.showVariant = true,
    this.showPrice = true,
    this.showSku = false,
    this.showExpiry = false,
    this.showLot = false,
    this.isDefault = false,
  });

  final String id;
  final String name;
  final double widthMm;
  final double heightMm;
  final LabelBarcodeType barcodeType;
  final bool showStoreName, showVariant, showPrice, showSku, showExpiry, showLot;
  final bool isDefault;

  /// The limits the server also enforces (templates: width up to its 110 mm cap; the printer head decides the real maximum at print time).
  static const minWidthMm = LabelSizes.minWidthMm, maxWidthMm = 110.0, minHeightMm = LabelSizes.minHeightMm, maxHeightMm = LabelSizes.maxHeightMm;

  /// The pre-made default (used until the store saves its own).
  static const builtinDefault = LabelTemplate(id: 'default-50x30', name: 'Standard 50 × 30 mm', isDefault: true);

  /// One of the built-in sizes (the shared list in [LabelSizes]).
  bool get isPresetSize => LabelSizes.presets.any((s) => (s.widthMm - widthMm).abs() < 0.05 && (s.heightMm - heightMm).abs() < 0.05);

  LabelTemplate copyWith({
    String? id,
    String? name,
    double? widthMm,
    double? heightMm,
    LabelBarcodeType? barcodeType,
    bool? showStoreName,
    bool? showVariant,
    bool? showPrice,
    bool? showSku,
    bool? showExpiry,
    bool? showLot,
    bool? isDefault,
  }) =>
      LabelTemplate(
        id: id ?? this.id,
        name: name ?? this.name,
        widthMm: widthMm ?? this.widthMm,
        heightMm: heightMm ?? this.heightMm,
        barcodeType: barcodeType ?? this.barcodeType,
        showStoreName: showStoreName ?? this.showStoreName,
        showVariant: showVariant ?? this.showVariant,
        showPrice: showPrice ?? this.showPrice,
        showSku: showSku ?? this.showSku,
        showExpiry: showExpiry ?? this.showExpiry,
        showLot: showLot ?? this.showLot,
        isDefault: isDefault ?? this.isDefault,
      );

  /// null = valid; otherwise the reason in words (the form shows it before anything is saved or sent).
  String? get problem {
    if (name.trim().isEmpty) return 'Give the template a name.';
    if (widthMm < minWidthMm || widthMm > maxWidthMm) return 'Width must be ${mmText(minWidthMm)}–${mmText(maxWidthMm)} mm.';
    if (heightMm < minHeightMm || heightMm > maxHeightMm) return 'Height must be ${mmText(minHeightMm)}–${mmText(maxHeightMm)} mm.';
    return null;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'widthMm': widthMm,
        'heightMm': heightMm,
        'barcodeType': barcodeType == LabelBarcodeType.code128 ? 'code128' : 'ean13',
        'showStoreName': showStoreName,
        'showVariant': showVariant,
        'showPrice': showPrice,
        'showSku': showSku,
        'showExpiry': showExpiry,
        'showLot': showLot,
        'isDefault': isDefault,
      };

  factory LabelTemplate.fromJson(Map<String, dynamic> j) {
    bool b(String k, bool d) => j[k] is bool ? j[k] as bool : d;
    double n(String k, double d) => j[k] is num ? round1((j[k] as num).toDouble()) : d;
    return LabelTemplate(
      id: '${j['id'] ?? ''}',
      name: '${j['name'] ?? ''}',
      widthMm: n('widthMm', 50),
      heightMm: n('heightMm', 30),
      barcodeType: j['barcodeType'] == 'code128' ? LabelBarcodeType.code128 : LabelBarcodeType.ean13,
      showStoreName: b('showStoreName', true),
      showVariant: b('showVariant', true),
      showPrice: b('showPrice', true),
      showSku: b('showSku', false),
      showExpiry: b('showExpiry', false),
      showLot: b('showLot', false),
      isDefault: b('isDefault', false),
    );
  }

  static String encodeList(List<LabelTemplate> l) => jsonEncode([for (final t in l) t.toJson()]);

  static List<LabelTemplate> decodeList(String? s) {
    if (s == null || s.isEmpty) return const [];
    try {
      final d = jsonDecode(s);
      if (d is! List) return const [];
      return [for (final x in d) if (x is Map) LabelTemplate.fromJson(x.cast<String, dynamic>())];
    } catch (_) {
      return const [];
    }
  }

  @override
  bool operator ==(Object other) => other is LabelTemplate && jsonEncode(other.toJson()) == jsonEncode(toJson());
  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// What one label shows: the product, its price in the store currency (MINOR units — never a float), and the code to scan.
class LabelItem {
  const LabelItem({
    required this.name,
    required this.priceMinor,
    this.variant = '',
    this.barcode = '',
    this.sku = '',
    this.expiry,
    this.lot = '',
    this.qty = 1,
    this.variantId = '',
  });
  final String name, variant, barcode, sku, lot, variantId;
  /// null = unknown (an older server does not send the price): the label then has no price row rather than a wrong one
  final int? priceMinor;
  final DateTime? expiry;
  final int qty;

  LabelItem withQty(int q) => LabelItem(name: name, priceMinor: priceMinor, variant: variant, barcode: barcode, sku: sku, expiry: expiry, lot: lot, qty: q, variantId: variantId);
  LabelItem withBarcode(String b) => LabelItem(name: name, priceMinor: priceMinor, variant: variant, barcode: b, sku: sku, expiry: expiry, lot: lot, qty: qty, variantId: variantId);
  LabelItem withPrice(int p) => LabelItem(name: name, priceMinor: p, variant: variant, barcode: barcode, sku: sku, expiry: expiry, lot: lot, qty: qty, variantId: variantId);

  /// No barcode of its own → the label is NOT printed until one is generated (a label must never carry a code the till cannot find).
  bool get hasBarcode => barcode.trim().isNotEmpty;
}

extension InvRowLabel on InvRow {
  /// A stock-list / stock-detail row as a label (no price row when an older server does not send the price).
  LabelItem toLabelItem({int qty = 1, String lot = '', DateTime? expiry}) =>
      LabelItem(name: productName, variant: optionsLabel, priceMinor: priceMinor, barcode: barcode ?? '', sku: sku, lot: lot, expiry: expiry, qty: qty, variantId: variantId);
}
