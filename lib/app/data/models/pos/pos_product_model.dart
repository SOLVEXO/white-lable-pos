import 'package:solvexo_pos/app/modules/category/models/product_model.dart';
import 'package:get/get.dart';

/// A single purchasable variant of a POS product (e.g. size/color combination).
/// Mirrors the backend's embedded ProductVariant as returned by
/// GET /api/pos/products/:storeId, /products/search and /products/barcode/:storeId/:barcode.
class PosProductVariant {
  final String variantId;
  final String sku;
  final String? barcode;
  final String? hsCode; // PCT / HS code (G2.5/G2.6)
  final double price;
  final double? compareAtPrice;
  final num stock; // decimal kg for a weighed item
  /// Sold without tracking stock (the server skips the stock check/decrement
  /// for these). `stock` is meaningless when this is true.
  final bool unlimitedStock;

  /// L7: sold by weight — the cart holds grams and the server takes a fractional quantity (kg).
  final bool soldByWeight;
  final List<VariantOption> options;
  final bool isDefault;
  final List<String> images;

  const PosProductVariant({
    required this.variantId,
    required this.sku,
    this.barcode,
    this.hsCode,
    required this.price,
    this.compareAtPrice,
    required this.stock,
    this.unlimitedStock = false,
    this.soldByWeight = false,
    this.options = const [],
    required this.isDefault,
    this.images = const [],
  });

  /// Can be added to a cart: tracked stock remains, or stock isn't tracked.
  bool get isAvailable => unlimitedStock || stock > 0;

  /// A copy at a different unit price (the server's current price, taken from a quote).
  PosProductVariant withPrice(double newPrice) => PosProductVariant(
        variantId: variantId, sku: sku, barcode: barcode, hsCode: hsCode, price: newPrice, compareAtPrice: compareAtPrice, stock: stock,
        unlimitedStock: unlimitedStock, soldByWeight: soldByWeight, options: options, isDefault: isDefault, images: images,
      );

  /// A copy with a different on-hand count (the till's stock after its own unsynced sales).
  PosProductVariant withStock(num newStock) => PosProductVariant(
        variantId: variantId, sku: sku, barcode: barcode, hsCode: hsCode, price: price, compareAtPrice: compareAtPrice, stock: newStock,
        unlimitedStock: unlimitedStock, soldByWeight: soldByWeight, options: options, isDefault: isDefault, images: images,
      );

  /// For the on-device cart/catalog caches (so a restart or an offline start can rebuild the same product).
  Map<String, dynamic> toJson() => {
        'variantId': variantId,
        'sku': sku,
        'barcode': barcode,
        'hsCode': hsCode,
        'price': price,
        'compareAtPrice': compareAtPrice,
        'stock': stock,
        'unlimitedStock': unlimitedStock,
        'soldByWeight': soldByWeight,
        'options': options.map((o) => o.toJson()).toList(),
        'isDefault': isDefault,
        'images': images,
      };

  /// Human-readable label for a variant picker, e.g. "Large / Blue".
  String get label {
    final parts = options.map((o) => o.value).where((p) => p.isNotEmpty);
    return parts.isNotEmpty ? parts.join(' / ') : sku;
  }

  factory PosProductVariant.fromJson(Map<String, dynamic> json) =>
      PosProductVariant(
        variantId: json['variantId'] as String? ?? json['_id'] as String? ?? '',
        sku: json['sku'] as String? ?? '',
        barcode: json['barcode'] as String?,
        hsCode: json['hsCode'] as String?,
        price: (json['price'] as num?)?.toDouble() ?? 0,
        compareAtPrice: (json['compareAtPrice'] as num?)?.toDouble(),
        stock: (json['stock'] as num?) ?? 0,
        unlimitedStock: json['unlimitedStock'] as bool? ?? false,
        soldByWeight: json['soldByWeight'] as bool? ?? false,
        options: (json['options'] as List? ?? [])
            .map((o) => VariantOption.fromJson(o as Map<String, dynamic>))
            .toList(),
        isDefault: json['isDefault'] as bool? ?? false,
        images: (json['images'] as List<dynamic>?)?.cast<String>() ?? const [],
      );
}

/// A POS-browsable product (type:'physical' only — the backend excludes
/// digital/service products from POS browse/search/barcode endpoints).
class PosProductModel {
  final String productId;
  final String name;
  final String type;
  final String? image;
  final String categoryId;
  final List<PosProductVariant> variants;

  const PosProductModel({
    required this.productId,
    required this.name,
    required this.type,
    this.image,
    required this.categoryId,
    required this.variants,
  });

  PosProductModel withVariants(List<PosProductVariant> v) => PosProductModel(productId: productId, name: name, type: type, image: image, categoryId: categoryId, variants: v);

  PosProductVariant? get defaultVariant =>
      variants.firstWhereOrNull((v) => v.isDefault) ??
      (variants.isNotEmpty ? variants.first : null);

  Map<String, dynamic> toJson() => {
        'productId': productId,
        'name': name,
        'type': type,
        'image': image,
        'categoryId': categoryId,
        'variants': variants.map((v) => v.toJson()).toList(),
      };

  bool get hasMultipleVariants => variants.length > 1;
  double get price => defaultVariant?.price ?? 0;
  String get sku => defaultVariant?.sku ?? '';
  num get totalStock => variants.fold<num>(0, (sum, v) => sum + v.stock);
  bool get hasUnlimitedStock => variants.any((v) => v.unlimitedStock);
  bool get inStock => variants.any((v) => v.isAvailable);
  bool get isOutOfStock => !inStock;
  bool get isLowStock => !isOutOfStock && !hasUnlimitedStock && totalStock <= 10;

  String? get displayImage {
    if (image != null && image!.isNotEmpty) return image;
    final variantImages = defaultVariant?.images ?? const [];
    return variantImages.isNotEmpty ? variantImages.first : null;
  }

  /// Matches a variant by id, or the default variant if [variantId] is null.
  PosProductVariant? variantById(String? variantId) {
    if (variantId == null) return defaultVariant;
    return variants.firstWhereOrNull((v) => v.variantId == variantId) ?? defaultVariant;
  }

  factory PosProductModel.fromJson(Map<String, dynamic> json) =>
      PosProductModel(
        productId: json['productId'] as String? ?? json['_id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        type: json['type'] as String? ?? 'physical',
        image: json['image'] as String?,
        categoryId: json['categoryId'] as String? ?? '',
        variants: (json['variants'] as List<dynamic>?)
                ?.map((e) => PosProductVariant.fromJson(e as Map<String, dynamic>))
                .toList() ??
            const [],
      );

  /// Builds a single-variant product from a barcode-lookup response, which
  /// returns `{ productId, name, type, image, variant: {...} }` (singular).
  factory PosProductModel.fromBarcodeJson(Map<String, dynamic> json) =>
      PosProductModel(
        productId: json['productId'] as String? ?? '',
        name: json['name'] as String? ?? '',
        type: json['type'] as String? ?? 'physical',
        image: json['image'] as String?,
        categoryId: json['categoryId'] as String? ?? '',
        variants: json['variant'] != null
            ? [PosProductVariant.fromJson(json['variant'] as Map<String, dynamic>)]
            : const [],
      );
}
