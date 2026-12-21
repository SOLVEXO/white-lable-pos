/// One page of the backend's catalogue delta (`GET api/pos/sync/:storeId/catalog`): rows changed since the caller's `updatedSince`,
/// plus the ids that stopped being sellable. Plain maps on purpose — they are stored as received and turned into [PosProductModel]s on read.
class CatalogDeltaPage {
  const CatalogDeltaPage({
    required this.serverTime,
    required this.more,
    required this.nextCursor,
    required this.products,
    required this.variants,
    required this.deletedVariantIds,
    required this.deletedProductIds,
  });

  /// Use as the next `updatedSince` once the whole delta (all pages) has been applied.
  final DateTime serverTime;
  final bool more;
  final String? nextCursor;
  final List<Map<String, dynamic>> products;
  final List<Map<String, dynamic>> variants;
  final List<String> deletedVariantIds;
  final List<String> deletedProductIds;

  factory CatalogDeltaPage.fromJson(Map<String, dynamic> j) {
    List<Map<String, dynamic>> maps(Object? v) => [for (final e in (v as List? ?? const [])) if (e is Map) e.cast<String, dynamic>()];
    List<String> ids(Object? v) => [for (final e in (v as List? ?? const [])) '$e'];
    final del = (j['deleted'] as Map?) ?? const {};
    return CatalogDeltaPage(
      serverTime: DateTime.tryParse('${j['serverTime']}') ?? DateTime.now().toUtc(),
      more: j['more'] == true,
      nextCursor: j['nextCursor'] as String?,
      products: maps(j['products']),
      variants: maps(j['variants']),
      deletedVariantIds: ids(del['variantIds']),
      deletedProductIds: ids(del['productIds']),
    );
  }
}
