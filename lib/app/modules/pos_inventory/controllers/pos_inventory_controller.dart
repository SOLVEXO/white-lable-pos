import 'package:solvexo_pos/app/data/services/catalog_sync_service.dart';
import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';
import 'package:solvexo_pos/app/components/custom_confirm_dialog.dart';
import 'package:solvexo_pos/app/data/models/inventory/inventory_models.dart';
import 'package:solvexo_pos/app/data/repositories/inventory_repository.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:flutter/material.dart';
import 'package:solvexo_pos/app/data/services/owner_gate.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/modules/pos_products/widgets/open_stock_detail.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';

class PosInventoryController extends GetxController {
  PosInventoryController({InventoryRepository? inventoryRepository})
      : _inventoryRepo = inventoryRepository ?? InventoryRepository();

  final InventoryRepository _inventoryRepo;

  final RxBool isLoading = true.obs;
  final RxBool isLoadingMore = false.obs;
  final RxBool showLowStockOnly = false.obs;
  final RxBool isAdjusting = false.obs;
  final RxList<InventoryProductSummary> products = <InventoryProductSummary>[].obs;
  final RxList<LowStockItem> lowStockItems = <LowStockItem>[].obs;
  final Rx<InventoryStats?> stats = Rx(null);

  final ScrollController scrollController = ScrollController();
  final TextEditingController stockController = TextEditingController();

  String _storeId = '';
  int _page = 1;
  bool _hasMore = true;
  bool get hasMore => _hasMore;

  @override
  void onInit() {
    super.onInit();
    _loadContext().then((_) => loadInventory());
    scrollController.addListener(() {
      if (!showLowStockOnly.value &&
          scrollController.position.pixels >= scrollController.position.maxScrollExtent - 300) {
        loadMore();
      }
    });
  }

  @override
  void onClose() {
    scrollController.dispose();
    stockController.dispose();
    super.onClose();
  }

  Future<void> _loadContext() async {
    _storeId = await AppPreferences.getStoreId() ?? '';
  }

  Future<void> loadInventory() async {
    if (_storeId.isEmpty) return;
    isLoading.value = true;
    _page = 1;
    try {
      final result = await _inventoryRepo.getStoreInventory(_storeId, page: _page);
      products.assignAll(result.page.items);
      stats.value = result.stats;
      _hasMore = result.page.hasMore;
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> loadMore() async {
    if (isLoadingMore.value || !_hasMore) return;
    isLoadingMore.value = true;
    try {
      final result = await _inventoryRepo.getStoreInventory(_storeId, page: _page + 1);
      products.addAll(result.page.items);
      _page++;
      _hasMore = result.page.hasMore;
    } finally {
      isLoadingMore.value = false;
    }
  }

  Future<void> loadLowStock() async {
    if (_storeId.isEmpty) return;
    isLoading.value = true;
    try {
      final summary = await _inventoryRepo.getLowStockSummary(_storeId);
      lowStockItems.assignAll(summary?.items ?? []);
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> toggleLowStockOnly() async {
    showLowStockOnly.value = !showLowStockOnly.value;
    if (showLowStockOnly.value) {
      await loadLowStock();
    } else {
      await loadInventory();
    }
  }

  Future<void> refreshData() => showLowStockOnly.value ? loadLowStock() : loadInventory();

  // ── Adjust stock ──────────────────────────────────────────────────────
  /// The inventory list only has an aggregate stock figure across all of a
  /// product's variants — to adjust the right one, the product's actual
  /// variants are fetched first, then either the single variant is adjusted
  /// directly or the cashier picks which one (mirrors
  /// PosHomeController._showVariantSheet's pattern).
  /// Row tap on "Stock on hand": the product's stock detail (reading is open to staff; the adjust button inside is owner-gated). Never silent.
  Future<void> openStockDetail(String productId, String productName) async {
    // the till's own catalogue knows the variants (and works for a PIN session); the old seller-level variants call is only a fallback
    try {
      if (Get.isRegistered<CatalogSyncService>()) {
        final sid = await AppPreferences.getStoreId() ?? '';
        final all = await Get.find<CatalogSyncService>().loadAll(sid);
        final p = all.firstWhereOrNull((x) => x.productId == productId);
        if (p != null && p.variants.isNotEmpty) {
          await openProductStockDetail(p);
          return;
        }
      }
    } catch (_) {}
    final variants = await _inventoryRepo.getProductVariants(productId);
    if (variants.isEmpty) {
      CustomAppSnackbar.error('Could not load stock details for this product.'.tr);
      return;
    }
    if (variants.length == 1) {
      await Get.toNamed<void>(Routes.posStockDetail, arguments: {'variantId': variants.first.variantId});
      return;
    }
    await AppBottomSheet.showGet<void>(
      Builder(builder: (context) {
        final p = context.palette;
        final t = context.type;
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final v in variants)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s2),
              child: AppCard(
                radius: Radii.rMd,
                onTap: () {
                  Get.back<void>();
                  Get.toNamed<void>(Routes.posStockDetail, arguments: {'variantId': v.variantId});
                },
                child: Row(children: [
                  Expanded(child: Text(v.label, style: t.body.copyWith(color: p.textPrimary))),
                  Text('@a0 in stock'.trParams({'a0': '${v.stock}'}), style: t.caption.copyWith(color: p.textMuted)),
                ]),
              ),
            ),
        ]);
      }),
      title: productName,
    );
  }

  Future<void> openAdjustStock(String productId, String productName) async {
    // Adjusting stock changes the store's books — the owner's on a registered device (viewing stock is open to staff).
    if (!await OwnerGate.ensure()) return;
    final variants = await _inventoryRepo.getProductVariants(productId);
    if (variants.isEmpty) {
      CustomAppSnackbar.error('Could not load stock details for this product.'.tr);
      return;
    }
    if (variants.length == 1) {
      _showAdjustDialog(productId, productName, variants.first);
    } else {
      _showVariantPicker(productId, productName, variants);
    }
  }

  void _showVariantPicker(String productId, String productName, List<InventoryVariant> variants) {
    AppBottomSheet.showGet(
      Builder(
        builder: (context) {
          final p = context.palette;
          final t = context.type;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...variants.map((v) => Padding(
                    padding: const EdgeInsets.only(bottom: Space.s2),
                    child: AppCard(
                      radius: Radii.rMd,
                      onTap: () {
                        Get.back();
                        _showAdjustDialog(productId, productName, v);
                      },
                      child: Row(children: [
                        Expanded(
                          child: Text(v.label, style: t.body.copyWith(color: p.textPrimary)),
                        ),
                        const SizedBox(width: Space.s3),
                        Text(
                          '@a0 in stock'.trParams({'a0': '${v.stock}'}),
                          style: t.caption.copyWith(color: p.textMuted),
                        ),
                      ]),
                    ),
                  )),
            ],
          );
        },
      ),
      title: 'Select Variant — @a0'.trParams({'a0': productName}),
    );
  }

  /// Reason for the adjustment currently being edited (sent to the backend).
  final RxString adjustReason = 'correction'.obs;

  void _showAdjustDialog(String productId, String productName, InventoryVariant variant) {
    if (variant.unlimitedStock) {
      CustomAppSnackbar.warning('This item has unlimited stock — there is no quantity to adjust.'.tr);
      return;
    }
    stockController.text = '${variant.stock}';
    adjustReason.value = 'correction';
    final ctx = Get.context;
    if (ctx == null) return;
    CustomConfirmDialog.show(
      ctx,
      title: 'Adjust Stock'.tr,
      confirmLabel: 'Save',
      contentBuilder: (context) {
        final p = context.palette;
        final t = context.type;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$productName${variant.label.isNotEmpty && variant.label != productName ? ' — ${variant.label}' : ''}',
              style: t.body.copyWith(color: p.textSecondary),
            ),
            const SizedBox(height: Space.s1),
            Text(
              'Current stock: @a0'.trParams({'a0': '${variant.stock}'}),
              style: t.caption.copyWith(color: p.textMuted),
            ),
            const SizedBox(height: Space.s3),
            AppTextField(
              label: 'New quantity'.tr,
              controller: stockController,
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: Space.s3),
            Text('Reason'.tr, style: t.label.copyWith(color: p.textSecondary)),
            const SizedBox(height: Space.s2),
            Obx(() => Wrap(
                  spacing: Space.s2,
                  runSpacing: Space.s2,
                  children: InventoryRepository.adjustmentReasons.entries
                      .map((e) => AppPill(
                            label: e.value,
                            selected: adjustReason.value == e.key,
                            onTap: () => adjustReason.value = e.key,
                          ))
                      .toList(),
                )),
          ],
        );
      },
      onConfirm: () => _saveStockAdjustment(variant),
    );
  }

  Future<void> _saveStockAdjustment(InventoryVariant variant) async {
    final newStock = int.tryParse(stockController.text.trim());
    if (newStock == null || newStock < 0) {
      CustomAppSnackbar.warning('Enter a valid stock quantity.'.tr);
      return;
    }
    final delta = newStock - variant.stock;
    if (delta == 0) {
      CustomAppSnackbar.warning('Quantity is unchanged.'.tr);
      return;
    }
    isAdjusting.value = true;
    try {
      final result = await _inventoryRepo.adjustVariantStock(
        storeId: _storeId,
        variantId: variant.variantId,
        delta: delta,
        reason: adjustReason.value,
      );
      if (result.success) {
        refreshSellCatalogAfterStockChange();
        CustomAppSnackbar.success('Stock updated.'.tr);
      } else {
        CustomAppSnackbar.error(result.message ?? 'Could not update stock.');
      }
      // Success or not, reload — a refusal usually means someone else changed the stock first.
      await refreshData();
    } finally {
      isAdjusting.value = false;
    }
  }
}
