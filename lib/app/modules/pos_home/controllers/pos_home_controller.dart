import 'package:solvexo_pos/utils/qty_format.dart';
import 'package:solvexo_pos/core/design/components/app_dialog.dart' show AppDialog;
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/data/services/online_gate.dart';
import 'package:solvexo_pos/app/data/promotions/promotion_cache.dart';
import 'package:solvexo_pos/app/data/scale/scale_barcode.dart';
import 'package:solvexo_pos/app/data/scale/scale_rules_cache.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/weight_sheet.dart';
import 'package:solvexo_pos/app/data/promotions/gift_card_tender.dart';
import 'package:solvexo_pos/app/data/promotions/promotion_engine.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart' show PendingSaleLocalStore;
import 'package:solvexo_pos/app/data/services/catalog_sync_service.dart';
import 'package:solvexo_pos/utils/receipt_logo.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/local/idempotency_intent_store.dart';
import 'package:solvexo_pos/app/data/local/pos_local_caches.dart';
import 'package:solvexo_pos/utils/money.dart';
import 'package:solvexo_pos/app/modules/pos_offline_return/controllers/offline_return_controller.dart';
import 'package:solvexo_pos/utils/sale_ledger.dart';
import 'package:solvexo_pos/utils/pos_totals.dart';
import 'dart:async';

import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_connectors_models.dart';
import 'package:solvexo_pos/app/data/models/customer/customer_model.dart';
import 'package:solvexo_pos/app/data/local/catalog_pricing_cache.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_catalog_admin_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_customer_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_inventory_models.dart' show InvCur;
import 'package:solvexo_pos/app/data/models/pos/pos_lot_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_settings_model.dart';
import 'package:solvexo_pos/app/data/repositories/category_repository.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/repositories/pos_payments_repository.dart';
import 'package:solvexo_pos/app/data/local/pending_qr_store.dart';
import 'package:solvexo_pos/app/data/services/network_status_service.dart';
import 'package:solvexo_pos/app/modules/pos_customers/views/customer_picker_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/cart_lot_advisor.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/sale_customer_state.dart';
import 'package:solvexo_pos/app/modules/pos_home/qr/raast_qr_controller.dart';
import 'package:solvexo_pos/app/modules/pos_home/qr/raast_qr_screen.dart';
import 'package:solvexo_pos/app/modules/pos_home/utils/qr_availability.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:solvexo_pos/app/data/services/pos_entitlement_service.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/modules/category/models/category_model.dart';
import 'package:solvexo_pos/app/modules/pos_home/utils/hid_scan_detector.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/manager_approval_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/pos_modifier_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/pos_variant_picker_sheet.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/utils/pos_role.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

// ── POS theme colours (shared across the POS module) ─────────────────────────

// ── Cart item (local only — not serialised) ───────────────────────────────────
class CartItem {
  final PosProductModel product;
  final PosProductVariant? variant;
  final RxInt quantity;

  /// G2.4 custom item: `standard` = the store tax rate, `exempt` = no tax on this line (only meaningful for custom items).
  final String taxCategory;
  final String customNote;

  /// G3.2: the lot the sale would take from (null = not lot-tracked / not known yet), whether that answer is live from the server (false =
  /// remembered from an earlier answer, shown as "as of"), and whether a manager approved selling EXPIRED units of this line.
  final Rxn<LotPreview> lotPreview = Rxn<LotPreview>();
  final RxBool lotPreviewLive = false.obs;
  final RxBool sellExpired = false.obs;

  /// G4.5: the options chosen for this line (part of its identity: a Large and a Small latte are two lines). The SERVER prices them.
  final List<ChosenModifier> modifiers;

  /// G4.5: the price book's price for this variant (the cashier picked a book at checkout), an on-screen estimate until the server's quote
  double? bookUnitPrice;

  /// G4.5: the server's unit price for a line it priced with modifiers or a price book (from the quote) — wins over every estimate
  double? serverUnitPrice;

  CartItem({required this.product, this.variant, int qty = 1, this.taxCategory = 'standard', this.customNote = '', this.modifiers = const [], this.bookUnitPrice, this.serverUnitPrice})
    : quantity = qty.obs;

  /// A line with no catalogue product (a service, a one-off, a price the shelf doesn't have). Never touches stock; the server
  /// prices and audits it, and asks for a manager above the store's limit. The product shell here only carries the name.
  factory CartItem.custom({required String id, required String name, required double price, int qty = 1, String taxCategory = 'standard', String note = ''}) {
    return CartItem(
      product: PosProductModel(
        productId: '$kCustomPrefix$id',
        name: name,
        type: 'custom',
        categoryId: '',
        variants: [PosProductVariant(variantId: 'custom', sku: 'CUSTOM', price: price, stock: 0, unlimitedStock: true, isDefault: true)],
      ),
      variant: null,
      qty: qty,
      taxCategory: taxCategory,
      customNote: note,
    );
  }

  static const kCustomPrefix = 'custom:';
  bool get isCustom => product.productId.startsWith(kCustomPrefix);
  bool get isTaxable => !isCustom || taxCategory != 'exempt';

  /// the list price (a custom item's price is its shell product's only variant)
  double get listPrice => variant?.price ?? product.price;

  /// Σ of the chosen options' price deltas, in minor units
  int get modifierDeltaMinor => modifiers.fold(0, (n, m) => n + m.priceDeltaMinor);

  /// What this line charges per unit: the server's price when it has priced the line, else (book price or list price) + the options.
  double get unitPrice {
    if (isCustom) return listPrice;
    if (serverUnitPrice != null) return serverUnitPrice!;
    final base = bookUnitPrice ?? listPrice;
    return modifiers.isEmpty ? base : base + Money.fromMinor(modifierDeltaMinor);
  }

  /// L7: a weighed item (sold by weight): [quantity] holds GRAMS, the unit price is per kg, and the server gets kg (grams / 1000).
  bool get byWeight => !isCustom && variant?.soldByWeight == true;
  double get qtyFactor => byWeight ? quantity.value / 1000 : quantity.value.toDouble();
  String get qtyLabel => byWeight ? '${(quantity.value / 1000).toStringAsFixed(3)} kg' : '${quantity.value}';

  /// the name a weighed line carries on receipts and in the sale ledger ("Apples 0.350 kg"); other lines keep their own
  String get receiptName => byWeight ? '$displayName $qtyLabel' : displayName;

  double get lineTotal => unitPrice * qtyFactor;

  /// "Latte (Large, Extra shot)" — the same name the server gives the line
  String get displayName => '${product.name}${ChosenModifier.suffix(modifiers)}';

  /// The key used to deduplicate in the cart (different options = different lines).
  String get cartKey {
    final base = variant != null ? '${product.productId}_${variant!.variantId}' : product.productId;
    return modifiers.isEmpty ? base : '${base}_${ChosenModifier.key(modifiers)}';
  }
}

// ── How the last Charge ended (read by the sale-success view) ────────────────
/// [recorded] (L1): the sale is safely on this device and its receipt is out; the server learns of it in the background. To the cashier it is
/// a completed sale — whether the server is fast, slow or down.
enum SaleOutcome { completed, queuedOffline, recorded }

// ── Payment methods accepted by the backend ───────────────────────────────────
class PosPaymentMethod {
  static const cash = 'cash';
  static const card = 'card';
  static const other = 'other';
  static const raastQr = 'raast_qr';
  /// G3.3: spends the attached customer's store credit (online only; offered by the payment sheet, never one of the plain tiles)
  static const storeCredit = 'store_credit';

  /// The tenders every till offers. Raast QR is added by the payment sheet (it can be unavailable for a store).
  static const List<String> all = [cash, card, other];

  /// Everything the chooser lists, in order.
  static const List<String> tiles = [cash, card, other, raastQr];

  static bool isDigital(String method) => method == raastQr;

  static String label(String method) {
    switch (method) {
      case cash:
        return 'Cash'.tr;
      case card:
        return 'Card'.tr;
      case raastQr:
        return 'Raast QR'.tr;
      case storeCredit:
        return 'Store credit'.tr;
      case other:
        // The backend only has cash|card|other — bank transfer and any
        // other non-card electronic payment are recorded as 'other' with an
        // optional reference captured in the sale's notes (see
        // PosHomeController._buildNotes).
        return 'Bank / Other'.tr;
      default:
        return method;
    }
  }
}

// ── Controller ────────────────────────────────────────────────────────────────
class PosHomeController extends GetxController {
  PosHomeController({
    PosRepository? posRepository,
    CategoryRepository? categoryRepository,
    CartSnapshotStore? cartStore,
    CatalogCacheStore? catalogCache,
    SettingsCacheStore? settingsCache,
    PosPaymentsRepository? paymentsRepository,
    PendingQrStore? pendingQrStore,
    CartLotAdvisor? lotAdvisor,
    Future<String?> Function({required String reason, PosRepository? repository})? approval,
  }) : _approval = approval ?? ManagerApproval.request,
       _posRepo = posRepository ?? PosRepository(),
       _payRepo = paymentsRepository ?? PosPaymentsRepository(),
       _pendingQr = pendingQrStore ?? PendingQrStore.instance,
       _categoryRepo = categoryRepository ?? CategoryRepository(),
       _cartStore = cartStore ?? CartSnapshotStore.instance,
       _catalogCache = catalogCache ?? CatalogCacheStore.instance,
       _settingsCache = settingsCache ?? SettingsCacheStore.instance {
    _lots = lotAdvisor ?? CartLotAdvisor(repository: _posRepo, isOnline: () => _online, storeId: () => storeId.value);
    saleCustomer = SaleCustomerState(repository: _posRepo, storeId: () => storeId.value, isOnline: () => _online);
  }

  final PosRepository _posRepo;

  /// The repository this sale screen talks to (the sale-success screen reuses it for the receipt link, G6.4).
  PosRepository get posRepository => _posRepo;
  late final CartLotAdvisor _lots;

  /// G3.3: the attached customer's balances and the store's credit / loyalty rules, and the points chosen for this sale.
  late final SaleCustomerState saleCustomer;
  final Future<String?> Function({required String reason, PosRepository? repository}) _approval;
  final CategoryRepository _categoryRepo;
  final CartSnapshotStore _cartStore;
  final CatalogCacheStore _catalogCache;

  /// L1: the till's own catalogue, kept current in the background ([CatalogSyncService]). Null in tests that don't wire it.
  CatalogSyncService? get _catalogSync => Get.isRegistered<CatalogSyncService>() ? Get.find<CatalogSyncService>() : null;
  bool _usingLocalCatalog = false;
  List<PosProductModel> _localAll = [];
  Worker? _catalogRevision;
  Worker? _pricingRevision;
  Worker? _syncedAtWorker;

  final SettingsCacheStore _settingsCache;
  final PosPaymentsRepository _payRepo;
  final PendingQrStore _pendingQr;

  // ── Offline resilience ────────────────────────────────────────────────────
  /// The catalog / settings on screen came from the on-device cache (the server couldn't be reached) — prices and
  /// the tax rate may be out of date. [catalogUpdatedAt] / [settingsUpdatedAt] say how old.
  final RxBool catalogFromCache = false.obs;
  final Rxn<DateTime> catalogUpdatedAt = Rxn<DateTime>();
  final RxBool settingsFromCache = false.obs;
  final Rxn<DateTime> settingsUpdatedAt = Rxn<DateTime>();
  bool get isDataStale => catalogFromCache.value || settingsFromCache.value;

  /// The checkout currently being charged: its idempotency key and the moment Charge was tapped. Set on the first
  /// Charge tap, saved with the cart, reused on every retry / after a restart, cleared when the attempt reaches a
  /// final result or the cart is edited (a changed cart is a different sale and must not reuse the key).
  String? _pendingKey;
  DateTime? _pendingAt;
  Timer? _persistTimer;
  bool _restoring = false;

  // ── Session context (loaded from prefs) ───────────────────────────────────
  final RxString sessionId = ''.obs;
  final RxString registerId = ''.obs;
  String? _registerName; // L1.1: its short code starts the receipt numbers (R1-000123)
  final RxString shiftId = ''.obs;
  final RxString employeeId = ''.obs;
  final RxString storeId = ''.obs;

  // ── UI state ──────────────────────────────────────────────────────────────
  final RxBool isLoadingProducts = true.obs;
  final RxBool isChargingOrHolding = false.obs;

  /// How the most recent Charge ended: [SaleOutcome.completed] (the server accepted it) or [SaleOutcome.queuedOffline]
  /// (saved on this device, will sync). Null when the last Charge failed, was declined, or no Charge has happened yet.
  /// Reset to null at the start of every [completeSale]; set only where the success / queued toast fires. Read-only for
  /// the UI (the sale-success view) — nothing outside [completeSale] writes it.
  final Rxn<SaleOutcome> lastOutcome = Rxn<SaleOutcome>();

  /// The receipt of that Charge: the server's receipt for [SaleOutcome.completed], the provisional `OFF-…` receipt for
  /// [SaleOutcome.queuedOffline] (null if it could not be built — the sale itself is safe in the queue either way).
  final Rxn<ReceiptData> lastReceipt = Rxn<ReceiptData>();

  /// G3.3: the sale the server just recorded (its points and tenders feed the success view). Null for a queued offline sale.
  final Rxn<PosSaleModel> lastSale = Rxn<PosSaleModel>();
  final RxBool isScanningBarcode = false.obs;

  // ── G2.4: coupon + custom items ───────────────────────────────────────────
  /// The coupon the server accepted for this cart (null = none). Coupons are online-only: applying one is a live check, and
  /// the sale that uses it is never queued. Mutually exclusive with a manual discount (the server refuses both together).
  final Rxn<PosAppliedCoupon> appliedCoupon = Rxn<PosAppliedCoupon>();
  /// True while a coupon is being checked with the server — the Apply button is disabled (double-submit protection).
  final RxBool isApplyingCoupon = false.obs;
  /// True while a custom item is being added (the manager approval step is asynchronous) — double-submit protection.
  final RxBool isAddingCustomItem = false.obs;
  /// The last manager who approved a custom item on this sale (kept in memory only; the server re-checks it on every charge).
  String? _approverToken;

  /// G3.2: the manager's token that approved selling EXPIRED units on this sale (kept only for the sale in progress).
  String? _expiredApproverToken;
  bool get hasCustomItems => cartItems.any((i) => i.isCustom);
  /// See PosRole.isCurrentEmployeeManager's doc comment — gates the
  /// discount field to match the backend's real, token-verified check.
  final RxBool isManager = false.obs;

  // ── Store settings (tax label/currency come from here) ─────────────────────
  final Rx<PosSettingsModel?> settings = Rx(null);
  final RxString currencySymbol = Money.symbol().obs;

  // ── Products ──────────────────────────────────────────────────────────────
  final RxList<PosProductModel> allProducts = <PosProductModel>[].obs;
  final RxString searchText = ''.obs;
  final RxString selectedCategoryId = 'All'.obs;
  final RxMap<String, String> _categoryNames = <String, String>{}.obs;
  final RxBool isLoadingMoreProducts = false.obs;
  final ScrollController productScrollController = ScrollController();
  Timer? _debounce;
  int _productPage = 1;
  bool _hasMoreProducts = true;
  bool get hasMoreProducts => _hasMoreProducts;

  // ── HID (keyboard-wedge) barcode scanning ───────────────────────────────
  late final HidScanDetector _hidScanDetector;

  // ── Cart ──────────────────────────────────────────────────────────────────
  final RxList<CartItem> cartItems = <CartItem>[].obs;
  final TextEditingController searchController = TextEditingController();
  final TextEditingController noteController = TextEditingController();
  final TextEditingController customerController = TextEditingController();
  /// Set when a real customer is attached via the picker sheet (see
  /// [openCustomerPicker]) — sent as `customerId` on the sale. Cleared
  /// whenever [customerController]'s text is edited afterward, so a stale
  /// id is never sent alongside a name that no longer matches it.
  final Rx<CustomerModel?> selectedCustomer = Rx(null);
  final TextEditingController discountController = TextEditingController(
    text: '0',
  );
  final RxBool isPercentDiscount = false.obs;

  // ── Payment ───────────────────────────────────────────────────────────────
  final RxString selectedPayment = PosPaymentMethod.cash.obs;
  final List<String> paymentMethods = PosPaymentMethod.all;
  final TextEditingController tenderedController = TextEditingController();
  final TextEditingController paymentReferenceController = TextEditingController();
  // G5.4: card on a separate bank terminal (the store's switch): approval code from the slip (required), last 4 digits (optional), terminal name
  final RxBool cardExternalTerminal = false.obs;
  /// G5.5: the store fiscalises (an offline receipt prints "Fiscal pending"; online the server's answer decides)
  final RxBool fiscalOn = false.obs;
  final TextEditingController cardApprovalController = TextEditingController();
  final TextEditingController cardLast4Controller = TextEditingController();
  final TextEditingController cardTerminalController = TextEditingController();

  // ── Computed ──────────────────────────────────────────────────────────────
  /// Display labels for the category filter row: `'All'` plus every
  /// categoryId present in the loaded products, resolved to a friendly name
  /// where possible (falls back to the raw id if not resolved yet).
  List<String> get categories {
    final ids =
        allProducts
            .map((p) => p.categoryId)
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    return ['All', ...ids];
  }

  String categoryLabel(String categoryId) =>
      categoryId == 'All' ? 'All' : (_categoryNames[categoryId] ?? categoryId);

  List<PosProductModel> get filteredProducts {
    return allProducts.where((p) {
      final matchCat =
          selectedCategoryId.value == 'All' ||
          p.categoryId == selectedCategoryId.value;
      final q = searchText.value.toLowerCase();
      final matchSearch =
          q.isEmpty ||
          p.name.toLowerCase().contains(q) ||
          p.sku.toLowerCase().contains(q) ||
          p.variants.any((v) => (v.barcode ?? '').toLowerCase().contains(q));
      return matchCat && matchSearch;
    }).toList();
  }

  double get _rawDiscountInput => double.tryParse(discountController.text) ?? 0.0;

  /// A manual discount is typed (points cannot be combined with one).
  bool get isManualDiscountEntered => _rawDiscountInput > 0;

  // ── G3.3 loyalty redemption ───────────────────────────────────────────────────
  /// Points spent on this sale. Points cannot be combined with a coupon or a manual discount (the server refuses it), so they count as
  /// zero while one of those is on the sale, and never on a sale without a customer or while offline.
  int get redeemPointsEffective => (saleCustomer.attached && saleCustomer.pointsEnabled && appliedCoupon.value == null && _rawDiscountInput <= 0) ? saleCustomer.redeemPoints.value : 0;

  /// What those points take off the sale, in the sale's major units. Display only — the server prices the redemption and its total is
  /// what the sale is charged; this is the same figure (a flat amount discount).
  double get redeemValueMajor => redeemPointsEffective <= 0 ? 0 : Money.fromMinor(redeemPointsEffective * (saleCustomer.rules.redeemMinorPerPoint ?? 0));

  /// The cart's subtotal in minor units (before any discount).
  int get _subtotalMinor => Money.toMinor(PosTotals.compute([for (final i in cartItems) (price: i.unitPrice, qty: i.qtyFactor, taxable: i.isTaxable)], exponent: Money.exponent, percentDiscount: false, discountInput: 0, taxRate: 0).subtotal);

  /// Most points that can be spent on the cart as it is now.
  int get maxRedeemPoints => saleCustomer.maxPoints(_subtotalMinor);

  void setRedeemPoints(int v) {
    if (!saleCustomer.pointsEnabled || !_online) return;
    final max = maxRedeemPoints;
    saleCustomer.redeemPoints.value = v < 0 ? 0 : (v > max ? max : v);
    cartItems.refresh();
  }

  /// The store's tax rate from POS settings (0.08 = 8%). NOT typed by the cashier — the server applies the same
  /// rate and ignores any client tax, so a cashier-editable field would be a lie.
  double get taxRate => settings.value?.taxRate ?? 0.0;
  String get taxLabel => settings.value?.taxRatePercentLabel ?? '0%';

  /// Cart pricing exactly as the server will compute it (see PosTotals). Display only — the server decides.
  PosTotals get totals {
    final promoM = _promoTotalMinor;
    if (_rawDiscountInput <= 0 && promoM > 0) {
      // L5: automatic promotions are one flat discount; a coupon stacks on what is left (the server's order)
      var off = promoM;
      final c = _couponActive ? appliedCoupon.value : null;
      if (c != null) {
        final rem = _subtotalMinor - promoM;
        off += c.discountType == 'percentage' ? (rem * c.discountValue / 100).round() : Money.toMinor(c.discountValue).clamp(0, rem);
      }
      return PosTotals.compute(
        [for (final i in cartItems) (price: i.unitPrice, qty: i.qtyFactor, taxable: i.isTaxable)],
        exponent: Money.exponent,
        percentDiscount: false,
        discountInput: Money.fromMinor(off),
        taxRate: taxRate,
      );
    }
    return _plainTotals;
  }

  PosTotals get _plainTotals => PosTotals.compute(
        [for (final i in cartItems) (price: i.unitPrice, qty: i.qtyFactor, taxable: i.isTaxable)],
        exponent: Money.exponent,
        percentDiscount: redeemValueMajor > 0 ? false : (appliedCoupon.value != null ? appliedCoupon.value!.discountType == 'percentage' : isPercentDiscount.value),
        discountInput: redeemValueMajor > 0 ? redeemValueMajor : (appliedCoupon.value != null ? appliedCoupon.value!.discountValue : _rawDiscountInput),
        taxRate: taxRate,
      );

  // ── L5 automatic promotions ───────────────────────────────────────────────────
  /// Promotions adopted from the server's quote (same shape as the till's own result); null = use the till's own engine result.
  List<({String promotionId, String name, int amountMinor})>? _serverPromosList;
  String? _serverPromosSig;
  List<({String promotionId, String name, int amountMinor})>? get _serverPromosValue => _serverPromosSig == _cartSig() ? _serverPromosList : null;
  String _cartSig() => [for (final c in cartItems) '${c.cartKey}x${c.quantity.value}@${Money.toMinor(c.unitPrice)}'].join('|');

  /// What the cached promotions take off this cart. Never combined with a manual discount or loyalty points (the cashier's explicit choice wins).
  PromoResult get promo {
    final all = PromotionCache.shared.promotions.toList(); // reads the Rx so Obx rebuilds when the list syncs
    if (all.isEmpty || cartItems.isEmpty || _rawDiscountInput > 0) return PromoResult.none;
    if (saleCustomer.attached && saleCustomer.redeemPoints.value > 0) return PromoResult.none;
    final lines = _promoLines();
    if (lines.isEmpty) return PromoResult.none;
    return PromotionEngine(exp: Money.exponent).apply(lines: lines, promotions: all, now: DateTime.now());
  }

  List<PromoLine> _promoLines() => [
        for (final c in cartItems)
          if (!c.isCustom) PromoLine(id: c.cartKey, productId: c.product.productId, categoryId: c.product.categoryId.isEmpty ? null : c.product.categoryId, unitMinor: c.byWeight ? Money.toMinor(c.lineTotal) : Money.toMinor(c.unitPrice), qty: c.byWeight ? 1 : c.quantity.value),
      ];

  /// An exclusive promotion that won stands alone: a coupon on the sale is ignored (and the server would refuse it).
  bool get _couponActive => appliedCoupon.value != null && !promo.blocksCoupon;
  String? get _couponCodeEffective => _couponActive ? appliedCoupon.value?.code : null;

  /// The promotion lines for the screen, the receipt and the sale payload.
  List<({String promotionId, String name, int amountMinor})> get promoLines => _serverPromosValue ?? [for (final a in promo.applied) (promotionId: a.promotionId, name: a.name, amountMinor: a.amountMinor)];

  int get _promoTotalMinor => promoLines.fold(0, (n, l) => n + l.amountMinor);

  List<Map<String, dynamic>>? get _promoPayload {
    final l = promoLines;
    return l.isEmpty ? null : [for (final x in l) {'promotionId': x.promotionId, 'name': x.name, 'amountMinor': x.amountMinor}];
  }

  /// A discount above the store's maximum needs a manager (PromotionGuard). Cost is not on the till, so below-cost is the server's check.
  bool get promoNeedsManager => PromotionGuard(maxDiscountPercent: PromotionCache.shared.maxDiscountPercent.value).needsManager(lines: _promoLines(), result: promo);
  bool _promoApproved = false;

  double get subtotal => totals.subtotal;
  double get discountValue => totals.discount;
  double get taxValue => totals.tax;
  double get total => totals.total;

  /// The discount asked for is more than the subtotal — the server rejects it, so Charge/Hold are blocked.
  bool get isDiscountInvalid => totals.discountExceedsSubtotal;

  int get itemCount => cartItems.fold(0, (sum, i) => sum + (i.byWeight ? 1 : i.quantity.value));
  bool get hasItems => cartItems.isNotEmpty;

  void toggleDiscountType() {
    isPercentDiscount.value = !isPercentDiscount.value;
    cartItems.refresh();
  }

  // ── Payment (single or split tender) ──────────────────────────────────────────
  // The server validates all of this again (card/other can't exceed the total, cash may exceed → change); the
  // checks here only tell the cashier what the server will accept.
  final RxBool isSplitPayment = false.obs;
  final RxList<SplitPaymentLine> splitLines = <SplitPaymentLine>[].obs;

  double get tenderedAmount => double.tryParse(tenderedController.text) ?? 0.0;

  /// The tenders as entered: one line (cash = what was handed over; card/other = the whole total) or the split rows.
  List<PosPaymentEntry> get paymentEntries {
    if (isSplitPayment.value) {
      return [
        for (final l in splitLines)
          if (l.amountValue > 0) PosPaymentEntry(l.method.value, l.amountValue),
      ];
    }
    final method = selectedPayment.value;
    return [PosPaymentEntry(method, method == PosPaymentMethod.cash ? tenderedAmount : total)];
  }

  PosPaymentCheck get paymentCheck => PosPaymentCheck.evaluate(total, paymentEntries, exponent: Money.exponent);

  // ── Raast QR (G2.3) ───────────────────────────────────────────────────────────
  /// QR payments already CONFIRMED for the checkout in progress, by QR line index: if the sale then fails to save, the next
  /// Charge attaches the SAME payment instead of charging the customer again. Dropped when the amount no longer matches.
  final Map<int, ({String intentId, int amountMinor})> _qrConfirmed = {};
  bool _qrStarted = false;

  /// Whether the till can reach the server (observable: read it inside an Obx).
  bool get tillOnline => _online;

  bool get _online => !Get.isRegistered<NetworkStatusService>() || Get.find<NetworkStatusService>().isOnline.value;

  /// Is Raast QR usable now? (store verified by the server · internet) — and what to tell the user when it is not.
  QrAvailabilityInfo get qrAvailability => QrAvailabilityRules.evaluate(
        verified: PosEntitlementService.maybe?.digitalPaymentsEnabled.value,
        online: _online,
        isManager: isManager.value,
      );

  /// QR lines of the checkout as entered: (line index, amount in minor units, from the split row or the whole total).
  List<({int index, int amountMinor})> _qrLines(double chargeTotal) {
    if (isSplitPayment.value) {
      return [
        for (var i = 0; i < splitLines.length; i++)
          if (splitLines[i].method.value == PosPaymentMethod.raastQr && splitLines[i].amountValue > 0) (index: i, amountMinor: Money.toMinor(splitLines[i].amountValue)),
      ];
    }
    return selectedPayment.value == PosPaymentMethod.raastQr ? [(index: 0, amountMinor: Money.toMinor(chargeTotal))] : const [];
  }

  bool get hasQrLine => _qrLines(total).isNotEmpty;

  /// The tenders a split row may choose from: the usual three, plus Raast QR when it is usable and no OTHER row already uses it
  /// (one QR per checkout in the till; the server itself accepts several). A row that already is QR keeps its choice listed.
  List<String> splitChoicesFor(int index) {
    final qrTaken = [for (var i = 0; i < splitLines.length; i++) if (i != index && splitLines[i].method.value == PosPaymentMethod.raastQr) i].isNotEmpty;
    final isQr = index >= 0 && index < splitLines.length && splitLines[index].method.value == PosPaymentMethod.raastQr;
    final offerQr = isQr || (!qrTaken && qrAvailability.isAvailable);
    final isCredit = index >= 0 && index < splitLines.length && splitLines[index].method.value == PosPaymentMethod.storeCredit;
    final creditTaken = [for (var i = 0; i < splitLines.length; i++) if (i != index && splitLines[i].method.value == PosPaymentMethod.storeCredit) i].isNotEmpty;
    final offerCredit = isCredit || (!creditTaken && storeCreditOffered);
    return [...PosPaymentMethod.all, if (offerQr) PosPaymentMethod.raastQr, if (offerCredit) PosPaymentMethod.storeCredit];
  }

  // ── L5 gift card tender ───────────────────────────────────────────────────────
  late final GiftCardTender _gift = GiftCardTender(_posRepo, isOnline: () => _online);
  final Set<String> _giftRedeemed = {}; // saleRefs redeemed for the checkout in progress (to give back if the sale fails)

  static bool isGiftLine(SplitPaymentLine l) => l.method.value == PosPaymentMethod.other && l.reference.text.startsWith('GC:');
  List<SplitPaymentLine> get giftCardLines => [for (final l in splitLines) if (isGiftLine(l)) l];
  /// the masked gift card reference of a tender entry (for the receipt), null for any other tender
  String? _giftRefFor(({List<Map<String, dynamic>>? payments, double? amountTendered, String? reference, String method}) pay, PosPaymentEntry e) {
    if (e.method != PosPaymentMethod.other) return null;
    for (final p in pay.payments ?? const <Map<String, dynamic>>[]) {
      final r = '${p['reference'] ?? ''}';
      if (p['method'] == 'other' && r.startsWith('GC:') && ((p['amount'] as num?)?.toDouble() ?? -1) == e.amount) return r;
    }
    return null;
  }

  String _giftCode(SplitPaymentLine l) => l.reference.text.substring(3);
  static String maskGift(String code) => 'GC:••${code.length <= 4 ? code : code.substring(code.length - 4)}';

  /// Puts a gift card on the sale as a tender: the whole balance, or what is still due if that is less. Online only (the balance lives on the
  /// server). Money is taken from the card only when Charge is pressed. Returns an error message or null.
  Future<String?> addGiftCard(String raw) async {
    final code = raw.trim().toUpperCase();
    if (code.isEmpty) return 'Enter the gift card code.';
    if (!hasItems) return 'Add items to the sale first.';
    if (!ServerCapabilities.advertises('giftCards')) return 'Gift cards are not available on this server yet.';
    if (!await OnlineGate.available()) return OnlineRequiredException('Gift cards').message;
    if (giftCardLines.any((l) => _giftCode(l) == code)) return 'This card is already on the sale.';
    final b = await _posRepo.giftCardBalance(storeId.value, code);
    if (b == null) return 'Gift card not found, or the server could not be reached.';
    if ('${b['status']}' != 'active') return 'This gift card is ${b['status']}.';
    final balance = Money.toMinor((b['balance'] as num?)?.toDouble() ?? 0);
    if (balance <= 0) return 'This gift card has no balance left.';
    var due = Money.toMinor(total);
    if (!isSplitPayment.value) {
      for (final l in splitLines) {
        l.dispose();
      }
      splitLines.clear();
      isSplitPayment.value = true;
    } else {
      for (final l in splitLines) {
        due -= Money.toMinor(l.amountValue);
      }
    }
    if (due <= 0) return 'Nothing is left to pay.';
    final take = balance < due ? balance : due;
    splitLines.add(SplitPaymentLine(PosPaymentMethod.other)
      ..amount.text = Money.plain(Money.fromMinor(take))
      ..reference.text = 'GC:$code');
    if (take < due) splitLines.add(SplitPaymentLine(PosPaymentMethod.cash)..amount.text = Money.plain(Money.fromMinor(due - take)));
    cartItems.refresh();
    return null;
  }

  /// Balance of a card: ({code, balance, status}) or an error message. Online only.
  Future<({Map<String, dynamic>? card, String? error})> giftCardBalance(String raw) async {
    final code = raw.trim().toUpperCase();
    if (code.isEmpty) return (card: null, error: 'Enter the gift card code.');
    if (!ServerCapabilities.advertises('giftCards')) return (card: null, error: 'Gift cards are not available on this server yet.');
    if (!await OnlineGate.available()) return (card: null, error: OnlineRequiredException('Gift cards').message);
    final b = await _posRepo.giftCardBalance(storeId.value, code);
    return b == null ? (card: null, error: 'Gift card not found, or the server could not be reached.') : (card: b, error: null);
  }

  /// Sells a new card ([code] null → the server makes one) or activates a pre-printed one, or tops one up ([topUp]). [requestId] makes a retry
  /// of the same tap safe. Returns the card or an error message.
  Future<({Map<String, dynamic>? card, String? error})> giftCardWrite({required double amount, String? code, required bool topUp, required String requestId, String method = 'cash'}) async {
    if (amount <= 0) return (card: null, error: 'Enter an amount.');
    if (!ServerCapabilities.advertises('giftCards')) return (card: null, error: 'Gift cards are not available on this server yet.');
    if (!await OnlineGate.available()) return (card: null, error: OnlineRequiredException('Gift cards').message);
    final c = (code ?? '').trim().toUpperCase();
    final r = topUp ? await _posRepo.giftCardTopUp(storeId.value, code: c, amount: amount, requestId: requestId, sessionId: sessionId.value, method: method) : await _posRepo.giftCardSell(storeId.value, amount: amount, code: c.isEmpty ? null : c, requestId: requestId, sessionId: sessionId.value, method: method);
    if (r.success) return (card: r.data, error: null);
    return (card: null, error: r.connectivityError ? 'Could not reach the server. Try again.' : (r.message ?? 'The gift card could not be saved.'));
  }

  /// Takes the gift card amounts off their cards (idempotent per sale + card). False = something failed: nothing stays taken.
  Future<bool> _redeemGiftCards() async {
    final key = _pendingKey;
    if (key == null) return true;
    for (final l in giftCardLines) {
      final ref = '$key:${_giftCode(l)}';
      if (_giftRedeemed.contains(ref)) continue;
      final r = await _gift.pay(storeId.value, code: _giftCode(l), amount: l.amountValue, saleRef: ref);
      if (!r.ok) {
        CustomAppSnackbar.error(r.message ?? 'The gift card could not be used.');
        await _giveBackGiftCards();
        return false;
      }
      _giftRedeemed.add(ref);
    }
    return true;
  }

  /// Gives the money back to the cards when the sale did not happen (the reversal is idempotent and retried if the server is out of reach).
  Future<void> _giveBackGiftCards() async {
    final refs = _giftRedeemed.toList();
    _giftRedeemed.clear();
    for (final ref in refs) {
      if (!await _gift.reverse(storeId.value, ref)) await GiftCardReversals.add(storeId.value, ref);
    }
  }

  // ── G3.3 store credit tender ──────────────────────────────────────────────────
  /// Store credit can be offered: the store accepts it as a tender, a customer with a balance is on the sale, and the till is online.
  bool get storeCreditOffered => saleCustomer.storeCreditEnabled && saleCustomer.creditBalanceMinor > 0 && _online;

  /// What the split rows say is paid with store credit.
  double get storeCreditEntered => splitLines.where((l) => l.method.value == PosPaymentMethod.storeCredit).fold(0.0, (a, l) => a + l.amountValue);

  /// Why the store credit tender cannot be charged right now, in plain words (null = nothing in the way). The server decides in the end.
  String? get storeCreditIssue {
    if (!isSplitPayment.value || storeCreditEntered <= 0) return null;
    if (!_online) return customerErrorMessage('STORE_CREDIT_ONLINE_ONLY');
    if (!saleCustomer.attached) return customerErrorMessage('CUSTOMER_REQUIRED');
    if (Money.toMinor(storeCreditEntered) > saleCustomer.creditBalanceMinor) return 'That is more than the customer\'s store credit (${Money.format(saleCustomer.creditBalance)}).';
    return null;
  }

  /// Points chosen but the till went offline: the redemption cannot be checked, so the sale waits (it is never charged without them).
  String? get redeemIssue => saleCustomer.redeemPoints.value > 0 && redeemPointsEffective > 0 && !_online ? customerErrorMessage('LOYALTY_ONLINE_ONLY') : null;

  /// The first thing in the way of charging because of the customer's credit or points (null = nothing).
  String? get customerSaleIssue => storeCreditIssue ?? redeemIssue;

  /// One tap: pay with the customer's store credit — the whole amount due, or the whole balance with the rest left in a second row
  /// (cash) for the cashier to settle. Uses the split-payment rows.
  void useStoreCredit() {
    if (!storeCreditOffered) return;
    final due = Money.toMinor(total);
    final credit = saleCustomer.creditBalanceMinor < due ? saleCustomer.creditBalanceMinor : due;
    for (final l in splitLines) {
      l.dispose();
    }
    splitLines.clear();
    isSplitPayment.value = true;
    final creditLine = SplitPaymentLine(PosPaymentMethod.storeCredit)..amount.text = Money.plain(Money.fromMinor(credit));
    splitLines.add(creditLine);
    if (credit < due) {
      splitLines.add(SplitPaymentLine(PosPaymentMethod.cash)..amount.text = Money.plain(Money.fromMinor(due - credit)));
    }
    cartItems.refresh();
  }

  /// Shows the QR screen for every QR line that is not yet confirmed. True only when every QR line is confirmed.
  /// Nothing is charged here — a confirmed payment becomes a sale only when the server accepts the sale with that payment attached.
  Future<bool> _collectQr(double chargeTotal) async {
    final lines = _qrLines(chargeTotal);
    if (lines.isEmpty) return true;
    final info = qrAvailability;
    if (!info.isAvailable) {
      CustomAppSnackbar.warning(info.message ?? 'Raast QR is not available.');
      return false;
    }
    for (final l in lines) {
      final done = _qrConfirmed[l.index];
      if (done != null && done.amountMinor == l.amountMinor) continue; // paid already, the sale just did not save: attach it again
      _qrConfirmed.remove(l.index);
      _qrStarted = true;
      final r = await RaastQrScreen.collect(
        RaastQrController(
          amountMinor: l.amountMinor,
          sessionId: sessionId.value,
          saleAttemptKey: _pendingKey!,
          qrIndex: l.index,
          storeId: storeId.value,
          repository: _payRepo,
          store: _pendingQr,
          pollInterval: _qrPoll, // G6.1: the server's poll interval
        ),
        showSimulate: qrSimulateAllowed,
      );
      if (r.isConfirmed && r.intent != null) {
        _qrConfirmed[l.index] = (intentId: r.intent!.id, amountMinor: l.amountMinor);
        continue;
      }
      if (r.kind == QrResultKind.detached) return false; // the till was locked mid-payment: it resumes after unlock
      if (r.kind == QrResultKind.unavailable) CustomAppSnackbar.warning(r.message ?? 'Raast QR is not available.');
      if (r.kind == QrResultKind.expired || r.kind == QrResultKind.failed) CustomAppSnackbar.warning('No payment was taken. Choose a method to continue.'.tr);
      return false;
    }
    return true;
  }

  Duration get _qrPoll => Duration(milliseconds: ConnectorUiStore.current.raastPollAfterMs);

  /// G6.1: the "simulate paid" button — debug builds only, and only when the server says its provider is the mock (an older server that does
  /// not say: debug keeps it as before). Never in a release build.
  @visibleForTesting
  static bool get qrSimulateAllowed => kDebugMode && (ConnectorUiStore.current.raastSimulateAvailable ?? true);

  /// A QR payment found on this device after a restart / unlock: look it up on the server and carry on with the same checkout.
  /// Never creates a second payment. Paid → the sale is completed with it; still open → the QR screen reopens; over → forgotten.
  Future<void> resumePendingQr() async {
    final pq = await _pendingQr.read();
    if (pq == null) return;
    final sameCheckout = hasItems && pq.saleAttemptKey == _pendingKey;
    final r = await RaastQrScreen.collect(
      RaastQrController(
        amountMinor: pq.amountMinor,
        sessionId: sessionId.value,
        saleAttemptKey: pq.saleAttemptKey,
        qrIndex: pq.qrIndex,
        storeId: storeId.value,
        resumeFrom: pq,
        repository: _payRepo,
        store: _pendingQr,
        pollInterval: _qrPoll,
      ),
      showSimulate: qrSimulateAllowed,
    );
    if (!r.isConfirmed || r.intent == null) return;
    if (sameCheckout && _qrLines(total).any((l) => l.index == pq.qrIndex && l.amountMinor == pq.amountMinor)) {
      _qrConfirmed[pq.qrIndex] = (intentId: r.intent!.id, amountMinor: pq.amountMinor);
      CustomAppSnackbar.success('Payment received — completing the sale.'.tr);
      await completeSale();
    } else {
      await _pendingQr.clear();
      CustomAppSnackbar.warning('A Raast payment was received for a sale that is no longer open. A manager can match it in Needs attention.'.tr);
    }
  }

  double get changeDue => paymentCheck.change;
  bool get isCashUnderTendered => hasItems && !paymentCheck.covered && !paymentCheck.nonCashExceedsTotal;

  void toggleSplitPayment() {
    isSplitPayment.toggle();
    if (isSplitPayment.value && splitLines.isEmpty) {
      splitLines.add(SplitPaymentLine(PosPaymentMethod.card));
      splitLines.add(SplitPaymentLine(PosPaymentMethod.cash));
    }
    cartItems.refresh();
  }

  void addSplitLine() {
    if (splitLines.length >= 8) return;
    splitLines.add(SplitPaymentLine(PosPaymentMethod.cash));
  }

  void removeSplitLine(int index) {
    if (splitLines.length <= 1 || index < 0 || index >= splitLines.length) return;
    splitLines.removeAt(index).dispose();
    cartItems.refresh();
  }

  /// Puts what is still owed into a split row (card/other: the remainder; cash: what's left to hand over).
  void fillRemaining(int index) {
    final others = [
      for (var i = 0; i < splitLines.length; i++)
        if (i != index && splitLines[i].amountValue > 0) PosPaymentEntry(splitLines[i].method.value, splitLines[i].amountValue),
    ];
    final left = PosPaymentCheck.evaluate(total, others, exponent: Money.exponent).shortBy;
    splitLines[index].amount.text = Money.plain(left);
    cartItems.refresh();
  }

  /// Mirrors the backend's real, token-verified discount gate (createSale/
  /// completeSale/editHeldSaleItems all reject discount>0 without a
  /// verified manager token) — client-side so a cashier gets a clear
  /// message instead of a 403 after filling out the whole cart.
  bool get isDiscountBlocked => _rawDiscountInput > 0 && !isManager.value;

  bool get canCharge =>
      hasItems && paymentCheck.covered && !isDiscountBlocked && !isDiscountInvalid && !PosEntitlementService.isRestricted && customerSaleIssue == null;

  /// A weighed product in the cart shows its weight on the grid tile ("0.300 kg"), not the grams as a count. Null for a unit item.
  String? cartWeightLabelFor(PosProductModel p) {
    final lines = cartItems.where((c) => c.product.productId == p.productId && c.byWeight);
    if (lines.isEmpty) return null;
    final grams = lines.fold<int>(0, (n, c) => n + c.quantity.value);
    return formatQty(grams / 1000, unit: 'kg');
  }

  int cartQtyFor(PosProductModel p, [PosProductVariant? v]) {
    // every line of this product / variant (G4.5: different options are different lines)
    return cartItems
        .where((c) => c.product.productId == p.productId && (v == null || c.variant?.variantId == v.variantId))
        .fold(0, (n, c) => n + c.quantity.value);
  }

  // ── G4.5: modifier groups + price books (read from the server, cached for offline; the SERVER prices every line) ──
  final Rxn<ModifierGroups> modifierGroups = Rxn<ModifierGroups>();
  final RxList<PriceBook> priceBooks = <PriceBook>[].obs;

  /// the price book the cashier picked for this sale (null = normal prices, or the customer's own book, which the server applies)
  final Rxn<PriceBook> priceBook = Rxn<PriceBook>();

  /// L1.1: the price book of the customer on this sale (from the device's own copy of the assignments, or the picker's answer). The server
  /// applies it too when no book is picked, so a correct customer-priced sale leaves no price difference.
  final Rxn<PriceBook> customerBook = Rxn<PriceBook>();

  /// The book that prices this sale: the one the cashier picked, else the customer's — the server's own rule (a picked book wins).
  PriceBook? get effectiveBook {
    final picked = priceBook.value;
    if (picked != null) return picked;
    final b = customerBook.value;
    return b != null && b.inForceAt(DateTime.now().toUtc()) ? b : null;
  }

  Future<void> _reloadLocalBooks() async {
    final cs = _catalogSync;
    if (cs == null || storeId.value.isEmpty) return;
    final local = await cs.loadBooks(storeId.value);
    if (local.isNotEmpty) priceBooks.assignAll(local);
    await resolveCustomerBook(selectedCustomer.value?.id);
  }

  /// Looks up [customerId]'s book — [hintBookId] (the picker just told us) first, else the assignment kept on this device — and re-prices the cart lines.
  Future<void> resolveCustomerBook(String? customerId, {String? hintBookId}) async {
    PriceBook? found;
    if (customerId != null && customerId.isNotEmpty) {
      final cs = _catalogSync;
      final bookId = hintBookId ?? (cs == null ? null : await cs.customerBookId(storeId.value, customerId));
      if (bookId != null) {
        found = priceBooks.firstWhereOrNull((b) => b.id == bookId);
        if (found == null && cs != null) found = (await cs.loadBooks(storeId.value)).firstWhereOrNull((b) => b.id == bookId);
      }
    }
    // the customer may have been changed while we were looking
    if ((selectedCustomer.value?.id) != customerId && customerId != null) return;
    customerBook.value = found;
    for (final i in cartItems) {
      _applyBookEstimate(i);
    }
    cartItems.refresh();
  }

  Future<void> _loadPricing() async {
    final sid = storeId.value;
    if (sid.isEmpty) return;
    try {
      final g = await _posRepo.getModifierGroups(sid);
      if (g != null) {
        modifierGroups.value = g;
        unawaited(CatalogPricingCache.saveGroups(sid, g));
      } else {
        modifierGroups.value ??= await CatalogPricingCache.groups(sid);
      }
      final b = await _posRepo.getPriceBooks(sid);
      if (b != null) {
        priceBooks.assignAll(b.books);
        unawaited(CatalogPricingCache.saveBooks(sid, b));
      } else if (priceBooks.isEmpty) {
        final local = _catalogSync == null ? const <PriceBook>[] : await _catalogSync!.loadBooks(sid);
        priceBooks.assignAll(local.isNotEmpty ? local : ((await CatalogPricingCache.books(sid))?.books ?? const <PriceBook>[]));
      }
    } catch (e) {
      debugPrint('pricing: $e'); // options and books are extras: selling never waits for them
    }
  }

  /// the books the picker offers (in force now by their own window; the server has the last word)
  List<PriceBook> get bookChoices => priceBooks.where((b) => b.inForceAt(DateTime.now().toUtc())).toList(); // the server's UTC boundaries (store midnight)

  void setPriceBook(PriceBook? b) {
    priceBook.value = b;
    for (final i in cartItems) {
      _applyBookEstimate(i);
    }
    cartItems.refresh();
  }

  /// the book's price for the line as the on-screen estimate (the next quote replaces it with the server's)
  void _applyBookEstimate(CartItem i) {
    if (i.isCustom) return;
    i.serverUnitPrice = null;
    final m = effectiveBook?.entries[i.variant?.variantId];
    i.bookUnitPrice = m == null ? null : Money.fromMinor(m);
  }

  void _showModifierSheet(PosProductModel product, PosProductVariant variant, List<ModifierGroup> groups) {
    Get.bottomSheet(
      PosModifierSheet(product: product, variant: variant, groups: groups, controller: this),
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
    );
  }

  // ── Lifecycle ─────────────────────────────────────────────────────────────
  @override
  void onInit() {
    super.onInit();
    // G6.2: the home screen opens after every login, device setup and store switch → re-check what the backend supports (one probe)
    unawaited(ServerCapabilities.refresh());
    _loadContext().then((_) async {
      await _restoreCart();
      _attachPersistence();
      unawaited(resumePendingQr());
      _loadProducts();
      _loadSettings();
      unawaited(_loadPricing());
      final cs = _catalogSync;
      if (cs != null) _catalogRevision = ever<int>(cs.revision, (_) => unawaited(_loadLocalCatalog())); // a background pass changed something: refresh the grid from the device
      if (cs != null) {
        _syncedAtWorker = ever<DateTime?>(cs.lastSyncedAt, (at) {
          if (_usingLocalCatalog && at != null) {
            catalogUpdatedAt.value = at; // a pass that changed nothing still means the prices are current
          }
        });
      }
      if (cs != null) _pricingRevision = ever<int>(cs.pricingRevision, (_) => unawaited(_reloadLocalBooks())); // price books / assignments changed
      // After the context: the store's own categories are only returned when the store id is sent.
      unawaited(_loadCategoryNames());
    });
    unawaited(loadRecentSearches());
    PosRole.isCurrentEmployeeManager().then((v) => isManager.value = v);

    productScrollController.addListener(() {
      if (productScrollController.position.pixels >=
          productScrollController.position.maxScrollExtent - 300) {
        loadMoreProducts();
      }
    });

    _hidScanDetector = HidScanDetector(
      isArmed: () =>
          Get.currentRoute == Routes.posHome &&
          !(Get.isDialogOpen ?? false) &&
          !(Get.isBottomSheetOpen ?? false) &&
          FocusManager.instance.primaryFocus?.context?.widget is! EditableText,
      onScan: (code) => addProductByBarcode(code),
    )..start();
  }

  @override
  void onClose() {
    _catalogRevision?.dispose();
    _pricingRevision?.dispose();
    _syncedAtWorker?.dispose();
    _debounce?.cancel();
    _lots.dispose();
    _hidScanDetector.stop();
    productScrollController.dispose();
    searchController.dispose();
    noteController.dispose();
    customerController.dispose();
    discountController.dispose();
    tenderedController.dispose();
    paymentReferenceController.dispose();
    cardApprovalController.dispose();
    cardLast4Controller.dispose();
    cardTerminalController.dispose();
    for (final l in splitLines) {
      l.dispose();
    }
    super.onClose();
  }

  // ── Load session context from prefs ───────────────────────────────────────
  Future<void> _loadContext() async {
    sessionId.value = await AppPreferences.getPosSessionId() ?? '';
    registerId.value = await AppPreferences.getPosRegisterId() ?? '';
    _registerName = await AppPreferences.getPosRegisterName();
    shiftId.value = await AppPreferences.getPosShiftId() ?? '';
    employeeId.value = await AppPreferences.getPosEmployeeId() ?? '';
    storeId.value = await AppPreferences.getStoreId() ?? '';
  }

  // ── Store settings (currency symbol) ────────────────────────────────────
  Future<void> _loadSettings() async {
    if (storeId.value.isEmpty) return;
    final fresh = await _posRepo.getPosSettings(storeId.value);
    if (fresh != null) {
      settings.value = fresh;
      settingsFromCache.value = false;
      settingsUpdatedAt.value = DateTime.now();
      unawaited(_settingsCache.save(fresh));
    } else {
      // Can't reach the server: price and print receipts with the last settings we saw (tax rate, version, header…).
      final cached = await _settingsCache.load(storeId.value);
      if (cached != null && settings.value == null) {
        settings.value = cached.settings;
        settingsFromCache.value = true;
        settingsUpdatedAt.value = cached.savedAt;
      }
    }
    currencySymbol.value = Money.symbol(); // from the store's currency code, never free text
    unawaited(_loadConnectors());
    // G5.6: have the receipt logo bitmap ready for both paper widths before the first print (offline: the cached one)
    final logo = receiptLogoToPrint(settings.value);
    if (logo != null) {
      unawaited(ReceiptLogoStore.warm(logo, 58));
      unawaited(ReceiptLogoStore.warm(logo, 80));
    }
  }

  /// G5.4: which provider-dependent features the store has on (offline: keep what we last knew; the server never blocks an offline sale on them).
  Future<void> _loadConnectors() async {
    if (storeId.value.isEmpty) return;
    ConnectorsStatus? c;
    try {
      c = await _posRepo.getConnectors(storeId.value);
    } catch (_) {
      return; // keep what we knew; selling never depends on this read
    }
    if (c != null) {
      cardExternalTerminal.value = c.cardExternalTerminal;
      fiscalOn.value = c.fiscalOn;
    }
  }

  /// G5.4: the terminal details for a card line (empty fields left out).
  /// G6.1: only the fields the server lists (`connectors.ui.cardExternalTerminal.fields`; the G5.4 three when it says nothing).
  Map<String, dynamic> _cardTerminalFields(String approval) {
    final ui = ConnectorUiStore.current;
    String? v(String key, String text) => ui.field(key) != null && text.trim().isNotEmpty ? text.trim() : null;
    return {
      if (v('approvalCode', approval) != null) 'approvalCode': approval.trim(),
      if (v('last4', cardLast4Controller.text) != null) 'last4': cardLast4Controller.text.trim(),
      if (v('terminalLabel', cardTerminalController.text) != null) 'terminalLabel': cardTerminalController.text.trim(),
    };
  }

  /// G5.4: what the tenders send (tests).
  @visibleForTesting
  List<Map<String, dynamic>>? paymentLinesForTest() => _paymentPayload().payments;
  List<Map<String, dynamic>> buildItemsForTest() => _buildItems();

  /// G5.4: with the switch on, a card payment needs the slip's approval code (the server checks it too).
  bool get cardApprovalMissing {
    if (!cardExternalTerminal.value) return false;
    if (ConnectorUiStore.current.field('approvalCode')?.required != true) return false; // G6.1: the server says whether it is required
    if (isSplitPayment.value) return splitLines.any((l) => l.method.value == PosPaymentMethod.card && l.amountValue > 0 && l.reference.text.trim().isEmpty);
    return selectedPayment.value == PosPaymentMethod.card && cardApprovalController.text.trim().isEmpty;
  }

  /// Re-tries the server for the catalog and settings (the 'Refresh' on the stale-data bar).
  Future<void> refreshCatalogAndSettings() async {
    await _loadSettings();
    await _loadProducts();
    await _loadPricing();
  }

  // ── Products ──────────────────────────────────────────────────────────────
  static const _productPageSize = 40;

  /// L1: sells from the device's own catalogue once its first full pass is in (no server call at all); a background pass keeps it current and
  /// [CatalogSyncService.revision] reloads it. Before that (first run) the old paged server load still fills the grid, and the same background
  /// pass builds the local copy for next time.
  Future<bool> _loadLocalCatalog() async {
    final cs = _catalogSync;
    if (cs == null || storeId.value.isEmpty) return false;
    try {
      if (!await cs.isReady(storeId.value)) {
        unawaited(cs.sync());
        return false;
      }
      _localAll = await cs.loadAll(storeId.value);
      _usingLocalCatalog = true;
      _hasMoreProducts = false;
      final q = searchText.value.trim();
      allProducts.assignAll(q.isEmpty ? _localAll : _filterLocal(q));
      catalogUpdatedAt.value = cs.lastSyncedAt.value;
      final at = cs.lastSyncedAt.value;
      catalogFromCache.value = at == null || DateTime.now().difference(at) > const Duration(minutes: 30); // only SAY it is old when it really is
      unawaited(cs.sync());
      return true;
    } catch (e) {
      debugPrint('local catalog: $e');
      return false;
    }
  }

  List<PosProductModel> _filterLocal(String q) {
    final n = q.toLowerCase();
    return _localAll.where((p) => p.name.toLowerCase().contains(n) || p.variants.any((v) => v.sku.toLowerCase().contains(n) || (v.barcode ?? '').contains(q))).toList();
  }

  Future<void> _loadProducts() async {
    if (storeId.value.isEmpty) return;
    isLoadingProducts.value = true;
    _productPage = 1;
    try {
      if (await _loadLocalCatalog()) return;
      final result = await _posRepo.getProducts(
        storeId.value,
        page: _productPage,
        limit: _productPageSize,
      );
      if (result.items.isNotEmpty) {
        allProducts.assignAll(result.items);
        _hasMoreProducts = result.hasMore;
        catalogFromCache.value = false;
        catalogUpdatedAt.value = DateTime.now();
        unawaited(_catalogCache.save(storeId.value, allProducts));
      } else {
        // Nothing came back (offline / server down): sell from the last catalog we saw, and say how old it is.
        final cached = await _catalogCache.load(storeId.value);
        if (cached != null && cached.products.isNotEmpty) {
          allProducts.assignAll(cached.products);
          _hasMoreProducts = false;
          catalogFromCache.value = true;
          catalogUpdatedAt.value = cached.savedAt;
        } else {
          allProducts.assignAll(result.items);
          _hasMoreProducts = result.hasMore;
        }
      }
    } finally {
      isLoadingProducts.value = false;
    }
  }

  /// Loads the next page of the store's catalog — the Quick Sale grid used
  /// to fetch a single hardcoded 200-item page; this uses the same cursor
  /// pagination `getSales`/`getSessionHistory` already rely on. Only used
  /// while browsing (no active search text — a search already narrows the
  /// catalog via `searchProducts`, which returns its own unpaginated result).
  Future<void> loadMoreProducts() async {
    if (isLoadingMoreProducts.value || !_hasMoreProducts) return;
    if (searchText.value.trim().isNotEmpty) return;
    isLoadingMoreProducts.value = true;
    try {
      final result = await _posRepo.getProducts(
        storeId.value,
        page: _productPage + 1,
        limit: _productPageSize,
      );
      allProducts.addAll(result.items);
      _productPage++;
      _hasMoreProducts = result.hasMore;
      if (!catalogFromCache.value) unawaited(_catalogCache.save(storeId.value, allProducts));
    } finally {
      isLoadingMoreProducts.value = false;
    }
  }

  Future<void> _loadCategoryNames() async {
    try {
      final categories = await _categoryRepo.getCategories(storeId: storeId.value);
      if (categories == null) return;
      final map = <String, String>{};
      void flatten(List<CategoryModel> nodes) {
        for (final c in nodes) {
          map[c.id] = c.name;
          if (c.children.isNotEmpty) flatten(c.children);
        }
      }

      flatten(categories);
      _categoryNames.assignAll(map);
    } catch (_) {
      // Non-critical — category chips fall back to raw ids.
    }
  }

  // ── Recent searches (what the cashier searched for before — plain words, no customer data) ──
  final RxList<String> recentSearches = <String>[].obs;
  static const _recentKey = 'pos_recent_searches';

  Future<void> loadRecentSearches() async {
    try {
      final list = (await SharedPreferences.getInstance()).getStringList(_recentKey) ?? const <String>[];
      recentSearches.assignAll(list.take(6));
    } catch (_) {}
  }

  /// Remembers [term] (most recent first, no duplicates, at most 6). Called when the cashier submits a search or adds a found product.
  Future<void> rememberSearch(String term) async {
    final t = term.trim();
    if (t.length < 2) return;
    recentSearches.removeWhere((e) => e.toLowerCase() == t.toLowerCase());
    recentSearches.insert(0, t);
    if (recentSearches.length > 6) recentSearches.removeRange(6, recentSearches.length);
    try {
      await (await SharedPreferences.getInstance()).setStringList(_recentKey, recentSearches.toList());
    } catch (_) {}
  }

  Future<void> clearRecentSearches() async {
    recentSearches.clear();
    try {
      await (await SharedPreferences.getInstance()).remove(_recentKey);
    } catch (_) {}
  }

  /// Runs a remembered search again.
  void useRecentSearch(String term) {
    searchController.text = term;
    onSearchChanged(term);
  }

  void onSearchChanged(String v) {
    searchText.value = v;
    _debounce?.cancel();
    if (v.trim().isEmpty) {
      _loadProducts();
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      if (storeId.value.isEmpty) return;
      if (_usingLocalCatalog) {
        allProducts.assignAll(_filterLocal(v.trim())); // on-device search: instant, works with no connection
        return;
      }
      final results = await _posRepo.searchProducts(
        storeId: storeId.value,
        q: v.trim(),
      );
      allProducts.assignAll(results);
    });
  }

  // ── Cart actions ──────────────────────────────────────────────────────────
  /// [modifiers] = the options chosen in the modifier sheet; null = not asked yet (a product sold with options opens the sheet first).
  void addToCart(PosProductModel product, [PosProductVariant? variant, List<ChosenModifier>? modifiers]) {
    if (product.hasMultipleVariants && variant == null) {
      _showVariantSheet(product);
      return;
    }
    variant ??= product.defaultVariant;
    if (variant == null) return;
    // L1.1: the count on a till can be behind (a delivery, a return, another till). Never silently refuse a sale over it: warn, then let the
    // cashier go on — unless the store switched "Block sales when stock is 0" on. (Choosing the options of an item already accepted skips this.)
    if (modifiers == null && !variant.isAvailable && !cartItems.any((c) => c.product.productId == product.productId && c.variant?.variantId == variant!.variantId)) {
      if (settings.value?.blockSalesAtZeroStock == true) {
        CustomAppSnackbar.warning('@a0 shows 0 in stock and this store does not allow selling it.'.trParams({'a0': product.name}));
        return;
      }
      final v = variant;
      lastStockPrompt = confirmSellAnyway(product, v).then((ok) {
        if (ok) _addChecked(product, v, modifiers);
      });
      unawaited(lastStockPrompt);
      return;
    }
    _addChecked(product, variant, modifiers);
  }

  /// "Stock shows 0 here, sell anyway?" (replaceable in tests). Resolves false on Cancel / dismiss.
  Future<bool> Function(PosProductModel product, PosProductVariant variant) confirmSellAnyway = (product, variant) async {
    final ctx = Get.context;
    if (ctx == null) return true;
    return AppDialog.confirm(ctx, title: 'Stock shows 0 here, sell anyway?'.tr, message: '${product.name} shows ${variant.stock < 0 ? variant.stock : 0} in stock on this till. The count may be behind (a delivery, a return). The sale is recorded either way and a manager sees any real oversell.', confirmLabel: 'Sell anyway'.tr, cancelLabel: 'Cancel'.tr);
  };

  /// The last "sell anyway?" question (tests await it).
  Future<void> lastStockPrompt = Future<void>.value();

  // ── L6 home grid helpers ──────────────────────────────────────────────────────
  List<PosProductModel> get _catalogForTiles => _usingLocalCatalog && _localAll.isNotEmpty ? _localAll : allProducts;

  /// A product of the on-till catalogue by id (null if it is not there any more).
  PosProductModel? productById(String id) {
    for (final p in _catalogForTiles) {
      if (p.productId == id) return p;
    }
    return null;
  }

  bool categoryExists(String id) => _catalogForTiles.any((p) => p.categoryId == id);

  // ── L7 sell by weight ─────────────────────────────────────────────────────────
  /// Asks for the weight of a weighed item: grams, or null on cancel (replaceable in tests).
  Future<int?> Function(PosProductModel product, PosProductVariant variant, {int? initialGrams}) askWeight = (p, v, {initialGrams}) => WeightSheet.open(p, v, initialGrams: initialGrams);

  /// Puts [grams] of a weighed item on the sale (added to the same line if it is already there).
  void addWeighed(PosProductModel product, PosProductVariant variant, int grams) {
    if (grams <= 0) return;
    final item = CartItem(product: product, variant: variant, qty: grams);
    final idx = cartItems.indexWhere((c) => c.cartKey == item.cartKey);
    if (idx >= 0) {
      cartItems[idx].quantity.value += grams;
    } else {
      _applyBookEstimate(item);
      cartItems.add(item);
    }
    cartItems.refresh();
  }

  /// Changes the weight of a weighed line (0 removes it).
  Future<void> editWeight(CartItem item) async {
    final v = item.variant;
    if (v == null || !item.byWeight) return;
    final g = await askWeight(item.product, v, initialGrams: item.quantity.value);
    if (g == null) return;
    if (g <= 0) {
      removeFromCart(item);
    } else {
      item.quantity.value = g;
      cartItems.refresh();
    }
  }

  /// A scale label was scanned: finds the item by its scale code and puts the weighed amount on the sale. False = not ours (the normal
  /// barcode lookup carries on); true = handled (added, or the cashier was told why not).
  /// A weighed item was identified without a usable weight (a shelf label's 0 weight, or a plain item code): ASK the cashier — never 0 kg, never a silent 1 kg.
  Future<void> _askWeightAndAdd(PosProductModel p, PosProductVariant v) async {
    final g = await askWeight(p, v);
    if (g != null && g > 0) {
      addWeighed(p, v, g);
      _scanFeedback();
    }
  }

  bool _handleScaleLabel(String code) {
    final scan = ScaleRulesCache.shared.parser.parse(code);
    if (scan == null) return false;
    for (final p in (_usingLocalCatalog ? _localAll : allProducts)) {
      final v = p.variants.firstWhereOrNull((v) => v.barcode == ScaleBarcodeParser.scaleCode(scan.rule, scan.itemCode) || v.barcode == scan.itemCode || v.sku == scan.itemCode);
      if (v == null) continue;
      if (!v.soldByWeight) {
        CustomAppSnackbar.warning('@a0 is not set up to be sold by weight.'.trParams({'a0': p.name}));
        return true;
      }
      var grams = scan.grams;
      if (grams == null && scan.priceMinor != null && v.price > 0) {
        // a price label: the weight is what that price buys at the shelf price per kg (the server prices by weight; it can differ by a minor unit)
        grams = (scan.priceMinor! * 1000 / Money.toMinor(v.price)).round();
      }
      if (grams == null || grams <= 0) {
        // a 0-weight label (the shelf / product label prints the item code with no weight): ask for the weight
        pendingWeightPrompt = _askWeightAndAdd(p, v);
        return true;
      }
      addWeighed(p, v, grams);
      _scanFeedback();
      return true;
    }
    CustomAppSnackbar.error('No product found for that barcode.'.tr);
    return true;
  }

  void _addChecked(PosProductModel product, PosProductVariant variant, List<ChosenModifier>? modifiers) {
    if (variant.soldByWeight && modifiers == null) {
      unawaited(askWeight(product, variant).then((g) {
        if (g != null) addWeighed(product, variant, g);
      }));
      return;
    }
    final groups = modifiers == null ? (modifierGroups.value?.of(product.productId) ?? const <ModifierGroup>[]) : const <ModifierGroup>[];
    if (groups.isNotEmpty) {
      // after this event: the variant sheet that called us closes itself (Get.back) right after this returns
      final v = variant;
      Future<void>.delayed(Duration.zero, () => _showModifierSheet(product, v, groups));
      return;
    }
    if (searchText.value.trim().isNotEmpty) unawaited(rememberSearch(searchText.value)); // the search that found it is worth keeping
    final item = CartItem(product: product, variant: variant, modifiers: modifiers ?? const []);
    final idx = cartItems.indexWhere((c) => c.cartKey == item.cartKey);
    if (idx >= 0) {
      cartItems[idx].quantity.value++;
      _lots.request(cartItems[idx]);
    } else {
      _applyBookEstimate(item);
      cartItems.add(item);
      _lots.request(item);
    }
    cartItems.refresh();
  }

  void removeFromCart(CartItem item) => cartItems.remove(item);

  void increment(CartItem item) {
    item.quantity.value++;
    _lots.request(item);
    cartItems.refresh();
  }

  void decrement(CartItem item) {
    if (item.quantity.value <= 1) {
      cartItems.remove(item);
    } else {
      item.quantity.value--;
      _lots.request(item);
      cartItems.refresh();
    }
  }

  // ── Cart persistence (crash / kill / restart) ─────────────────────────────
  void _attachPersistence() {
    ever(cartItems, (_) => _onCartEdited());
    for (final c in [discountController, noteController, customerController, tenderedController, paymentReferenceController]) {
      c.addListener(_onCartEdited);
    }
    ever(selectedPayment, (_) => _onCartEdited());
    ever(isPercentDiscount, (_) => _onCartEdited());
    ever(isSplitPayment, (_) => _onCartEdited());
    ever(appliedCoupon, (_) => _onCartEdited());
  }

  /// Any edit to the cart or payment entry makes it a different sale: drop the in-flight key (reusing it would make
  /// the server answer with the OLD sale), and save the cart a moment later.
  void _onCartEdited() {
    _promoApproved = false;
    if (_restoring) return;
    if (!isChargingOrHolding.value) {
      _pendingKey = null;
      _pendingAt = null;
    }
    persistSoon();
  }

  void persistSoon() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 400), () => unawaited(persistNow()));
  }

  CartSnapshot _snapshot() => CartSnapshot(
        storeId: storeId.value,
        sessionId: sessionId.value,
        lines: [for (final i in cartItems) CartLineSnapshot(product: i.product.toJson(), variantId: i.variant?.variantId, qty: i.quantity.value, taxCategory: i.isCustom ? i.taxCategory : null, note: i.isCustom ? i.customNote : null, modifiers: [for (final m in i.modifiers) m.toJson()])],
        coupon: appliedCoupon.value?.toJson(),
        discountText: discountController.text,
        percentDiscount: isPercentDiscount.value,
        customerName: customerController.text,
        customerId: selectedCustomer.value?.id,
        note: noteController.text,
        payment: selectedPayment.value,
        tendered: tenderedController.text,
        paymentReference: paymentReferenceController.text,
        split: isSplitPayment.value,
        splitLines: [for (final l in splitLines) SplitLineSnapshot(method: l.method.value, amount: l.amount.text, reference: l.reference.text)],
        pendingKey: _pendingKey,
        pendingAt: _pendingAt,
        savedAt: DateTime.now(),
      );

  Future<void> persistNow() async {
    if (storeId.value.isEmpty || sessionId.value.isEmpty) return;
    await _cartStore.save(_snapshot());
  }

  /// Rebuilds the cart left by a crash / kill / restart (same store + same register session, recent), including the
  /// checkout that may have been in flight.
  @visibleForTesting
  Future<void> restoreCart() => _restoreCart();

  Future<void> _restoreCart() async {
    if (storeId.value.isEmpty || sessionId.value.isEmpty) return;
    final snap = await _cartStore.load(storeId: storeId.value, sessionId: sessionId.value);
    if (snap == null) return;
    _restoring = true;
    try {
      for (final l in snap.lines) {
        final product = PosProductModel.fromJson(l.product);
        final variant = l.variantId == null ? null : product.variantById(l.variantId);
        final item = CartItem(product: product, variant: variant, qty: l.qty, taxCategory: l.taxCategory ?? 'standard', customNote: l.note ?? '', modifiers: [for (final m in l.modifiers) ChosenModifier.fromJson(m)]);
        cartItems.add(item);
        _lots.request(item);
      }
      if (snap.coupon != null) appliedCoupon.value = PosAppliedCoupon.fromJson(snap.coupon!);
      discountController.text = snap.discountText;
      isPercentDiscount.value = snap.percentDiscount;
      customerController.text = snap.customerName;
      if (snap.customerId != null && snap.customerName.isNotEmpty) {
        selectedCustomer.value = CustomerModel(id: snap.customerId!, name: snap.customerName);
        saleCustomer.attach(PosCustomer(id: snap.customerId!, kind: 'pos', name: snap.customerName), null);
        unawaited(resolveCustomerBook(snap.customerId));
      }
      noteController.text = snap.note;
      selectedPayment.value = snap.payment;
      tenderedController.text = snap.tendered;
      paymentReferenceController.text = snap.paymentReference;
      if (snap.split) {
        isSplitPayment.value = true;
        for (final sl in snap.splitLines) {
          final line = SplitPaymentLine(sl.method);
          line.amount.text = sl.amount;
          line.reference.text = sl.reference;
          splitLines.add(line);
        }
      }
      _pendingKey = snap.pendingKey;
      _pendingAt = snap.pendingAt;
    } finally {
      _restoring = false;
    }
    if (cartItems.isNotEmpty) cartItems.refresh();
  }

  void clearSale() {
    if (_giftRedeemed.isNotEmpty) unawaited(_giveBackGiftCards()); // the checkout was given up after cards were charged
    _serverPromosList = null;
    _promoApproved = false;
    // Giving the checkout up releases any QR that was not paid (a paid one stays for a manager: it is money the till must not lose)
    final qrKey = _pendingKey;
    if (_qrStarted && qrKey != null) unawaited(_payRepo.cancelAttempt(qrKey));
    _qrStarted = false;
    _qrConfirmed.clear();
    unawaited(_pendingQr.clear());
    _pendingKey = null;
    _pendingAt = null;
    _persistTimer?.cancel();
    unawaited(_cartStore.clear());
    cartItems.clear();
    priceBook.value = null;
    customerBook.value = null;
    appliedCoupon.value = null;
    _approverToken = null;
    _expiredApproverToken = null;
    noteController.clear();
    customerController.clear();
    selectedCustomer.value = null;
    saleCustomer.detach();
    discountController.text = '0';
    isPercentDiscount.value = false;
    tenderedController.clear();
    paymentReferenceController.clear();
    cardApprovalController.clear();
    cardLast4Controller.clear(); // the terminal name stays for the next sale
    selectedPayment.value = PosPaymentMethod.cash;
    isSplitPayment.value = false;
    for (final l in splitLines) {
      l.dispose();
    }
    splitLines.clear();
  }

  /// Free-text note for the sale. (The card auth code / bank reference now travels on the payment line itself.)
  String _buildNotes() => noteController.text.trim();

  /// What goes to the server for the tenders: split rows as `payments`, or the single method with the
  /// cash handed over / the card or bank reference.
  ({List<Map<String, dynamic>>? payments, double? amountTendered, String? reference, String method}) _paymentPayload({double? chargeTotal}) {
    if (isSplitPayment.value) {
      final lines = [
        for (var i = 0; i < splitLines.length; i++)
          if (splitLines[i].amountValue > 0)
            {
              'method': splitLines[i].method.value,
              'amount': splitLines[i].amountValue,
              if (splitLines[i].method.value == PosPaymentMethod.raastQr && _qrConfirmed[i] != null) 'intentId': _qrConfirmed[i]!.intentId,
              if (splitLines[i].method.value != PosPaymentMethod.cash && splitLines[i].method.value != PosPaymentMethod.raastQr && splitLines[i].reference.text.trim().isNotEmpty) 'reference': isGiftLine(splitLines[i]) ? maskGift(_giftCode(splitLines[i])) : splitLines[i].reference.text.trim(),
              // G5.4: on a split, the card row's reference IS the terminal approval code
              if (cardExternalTerminal.value && splitLines[i].method.value == PosPaymentMethod.card) ..._cardTerminalFields(splitLines[i].reference.text),
            },
      ];
      return (payments: lines, amountTendered: null, reference: null, method: splitLines.first.method.value);
    }
    final method = selectedPayment.value;
    if (method == PosPaymentMethod.raastQr) {
      // the sale carries the CONFIRMED payment's id; the server checks it is paid, matches the amount and is not used elsewhere
      return (payments: [{'method': method, 'amount': chargeTotal ?? total, if (_qrConfirmed[0] != null) 'intentId': _qrConfirmed[0]!.intentId}], amountTendered: null, reference: null, method: method);
    }
    if (method == PosPaymentMethod.card && cardExternalTerminal.value) {
      return (payments: [{'method': method, 'amount': chargeTotal ?? total, ..._cardTerminalFields(cardApprovalController.text)}], amountTendered: null, reference: null, method: method);
    }
    return (
      payments: null,
      amountTendered: method == PosPaymentMethod.cash ? tenderedAmount : null,
      reference: method == PosPaymentMethod.cash ? null : paymentReferenceController.text.trim(),
      method: method,
    );
  }

  // ── Customer picker ───────────────────────────────────────────────────────
  Future<void> openCustomerPicker() async {
    if (storeId.value.isEmpty) return;
    final picked = await CustomerPickerSheet.open();
    if (picked != null) attachCustomer(picked.customer, picked.cur);
  }

  /// Attaches a customer to this sale (name field, id, and their balances / points for the payment sheet).
  void attachCustomer(PosCustomer c, InvCur? cur) {
    selectedCustomer.value = CustomerModel(id: c.id, name: c.name, email: c.email, phone: c.phone);
    customerController.text = c.name;
    saleCustomer.attach(c, cur);
    unawaited(resolveCustomerBook(c.id, hintBookId: c.priceBookId));
    if (c.existing) CustomAppSnackbar.warning('@a0 already has that phone number, so that customer was used.'.trParams({'a0': c.name}));
  }

  /// Call from the customer field's onChanged — a manual edit means the
  /// text no longer necessarily matches the previously-picked customer.
  void onCustomerTextChanged(String value) {
    if (selectedCustomer.value != null && value != selectedCustomer.value!.name) {
      selectedCustomer.value = null;
      saleCustomer.detach();
      unawaited(resolveCustomerBook(null));
    }
  }

  void selectPayment(String method) => selectedPayment.value = method;
  void selectCategory(String categoryId) =>
      selectedCategoryId.value = categoryId;
  Future<void> retryLoadProducts() => _loadProducts();

  // ── Variant picker ────────────────────────────────────────────────────────
  void _showVariantSheet(PosProductModel product) {
    Get.bottomSheet(
      PosVariantPickerSheet(product: product, controller: this),
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
    );
  }

  // ── Charge (complete sale) ────────────────────────────────────────────────
  // ── L1: local-first Charge ────────────────────────────────────────────────

  /// Local-first checkout on/off. On in the app; the legacy "ask the server first" path stays for the sales that genuinely need it (see
  /// [_chargesLocally]) and is what tests of that path switch to.
  static bool localFirstCheckout = true;

  /// How long the last local Charge took, from the tap to the receipt being on screen (ms) — measured, asserted by the performance test.
  int? lastChargeMs;

  /// A sale is recorded on the device FIRST unless a tender in it needs the server to say yes right now: a Raast QR (the customer pays on a QR
  /// screen), store credit, loyalty points, or a coupon on a backend too old to re-check it at sync. Those take the live path, behind a fast-fail
  /// reachability check (never a hang).
  bool get _chargesLocally {
    if (!localFirstCheckout || !Get.isRegistered<PendingSaleSyncService>()) return false;
    if (hasQrLine) return false;
    if (redeemPointsEffective > 0) return false;
    if (paymentEntries.any((e) => e.method == PosPaymentMethod.storeCredit)) return false;
    if (giftCardLines.isNotEmpty) return false;
    if (appliedCoupon.value != null && ServerCapabilities.olderServer) return false;
    return true;
  }

  bool get _hasOnlineOnlyTender => hasQrLine || giftCardLines.isNotEmpty || redeemPointsEffective > 0 || paymentEntries.any((e) => e.method == PosPaymentMethod.storeCredit) || (appliedCoupon.value != null && ServerCapabilities.olderServer);

  /// Write-ahead: the complete sale (lines, prices, tax, tenders, customer, approvals, idempotency key, clientCreatedAt, settingsVersion,
  /// session) and its receipt go to the encrypted local queue in ONE transaction; then the receipt is on screen and printing. Nothing here
  /// waits for the network — the sync engine takes it from there. The server stays authoritative: if it prices the sale differently it records
  /// the difference and the customer is never charged again.
  Future<void> _chargeLocally(({List<Map<String, dynamic>>? payments, double? amountTendered, String? reference, String method}) pay) async {
    final watch = Stopwatch()..start();
    final chargeTotal = total;
    final key = _pendingKey!;
    final madeAt = _pendingAt ?? DateTime.now();
    _registerName ??= await AppPreferences.getPosRegisterName(); // (read once; normally loaded with the context)
    final items = _buildItems();
    final hasCustom = cartItems.any((c) => c.isCustom);
    final needsToken = _rawDiscountInput > 0 || hasCustom;
    final employeeToken = needsToken ? (_approverToken ?? await AppPreferences.getPosEmployeeToken()) : null;
    final cashier = await AppPreferences.getPosEmployeeName();
    final name = customerController.text.trim().isEmpty ? 'Walk-in' : customerController.text.trim();
    final coupon = _couponCodeEffective;
    final promos = _promoPayload;
    final promoOff = Money.fromMinor(promoLines.fold<int>(0, (n, l) => n + l.amountMinor));
    final payload = _posRepo.localFirstPayload(
      storeId: storeId.value,
      sessionId: sessionId.value,
      registerId: registerId.value,
      employeeId: employeeId.value,
      items: items,
      discountType: promos != null ? 'amount' : (coupon == null ? (isPercentDiscount.value ? 'percent' : 'amount') : null),
      discountValue: promos != null ? promoOff : (coupon == null ? _rawDiscountInput : null),
      promotions: promos,
      clientTotal: chargeTotal,
      settingsVersion: settings.value?.settingsVersion,
      clientCreatedAt: madeAt,
      idempotencyKey: key,
      paymentMethod: pay.method,
      payments: pay.payments,
      amountTendered: pay.amountTendered,
      paymentReference: pay.reference,
      customerName: name,
      customerId: selectedCustomer.value?.id,
      notes: _buildNotes(),
      couponCode: coupon,
      priceBookId: priceBook.value?.id,
    );
    // units this sale takes off the shelf (tracked stock only; custom lines never touch stock)
    final taken = <String, int>{};
    for (final c in cartItems) {
      final v = c.variant;
      if (c.isCustom || v == null || v.unlimitedStock) continue;
      if (c.byWeight) continue; // a weighed item's stock is in kg; the server takes it
      taken[v.variantId] = (taken[v.variantId] ?? 0) + c.quantity.value;
    }
    // everything the receipt needs, captured NOW (the cart is cleared right after the write)
    final receiptInputs = _captureReceiptInputs(pay, chargeTotal, cashier: cashier, madeAt: madeAt, key: key);
    final res = await _posRepo.recordSaleLocally(
      ledger: _ledgerEntry(pay, key: key, madeAt: madeAt, name: name, chargeTotal: chargeTotal),
      payload: payload,
      employeeToken: employeeToken,
      stockTaken: taken,
      registerPrefix: PendingSaleLocalStore.registerCodeOf(_registerName, registerId.value),
      buildReceipt: (number) => receiptInputs(number),
    );
    // a crash after the write but before the screen moved on: the same key came back → show the receipt that was already saved
    ReceiptData? receipt;
    if (res.created) {
      receipt = receiptInputs(res.number);
    } else if (Get.isRegistered<PendingSaleSyncService>()) {
      receipt = (await Get.find<PendingSaleSyncService>().offlineReceiptFor(key))?.receipt;
    }
    final paidCash = _paidWithCash(pay);
    final soldProductIds = {for (final c in cartItems) if (!c.isCustom) c.product.productId};
    clearSale();
    Get.back(); // close cart sheet
    lastReceipt.value = receipt;
    lastOutcome.value = SaleOutcome.recorded;
    unawaited(_afterLocalSale(soldProductIds));
    _afterSalePrint(receipt, hadCash: paidCash);
    lastChargeMs = watch.elapsedMilliseconds;
    CustomAppSnackbar.success('Sale completed!'.tr);
  }

  /// L2.2 home-cart EXCHANGE mode: the items rung up here are the NEW items of an exchange. Opens the exchange screen (offline-capable, from the
  /// sale ledger) with them; when the exchange is saved the cart is cleared. Custom items are not part of an exchange.
  Future<void> startExchangeFromCart() async {
    if (cartItems.isEmpty) return;
    if (cartItems.any((c) => c.isCustom)) {
      CustomAppSnackbar.warning('Custom items cannot be part of an exchange. Remove them first.'.tr);
      return;
    }
    if (cartItems.any((c) => c.byWeight)) {
      CustomAppSnackbar.warning('Weighed items cannot be part of an exchange yet. Remove them first.'.tr);
      return;
    }
    final seed = ExchangeSeed([for (final c in cartItems) if (c.variant != null) (product: c.product, variant: c.variant!, qty: c.quantity.value)], onSaved: clearSale);
    Get.back<void>(); // close the cart sheet when it is open as one
    await Get.toNamed<void>('/pos/offline-return', arguments: seed);
  }

  /// L2.2: what this sale carried per line / how it was paid, for the on-device sale ledger (returns and exchanges offline are worked out from it).
  /// Written in the SAME transaction as the queue row. Priced by [PosTotals] — the server's own steps — so a later return's credit agrees with the server's.
  LedgerSale? _ledgerEntry(({List<Map<String, dynamic>>? payments, double? amountTendered, String? reference, String method}) pay,
      {required String key, required DateTime madeAt, required String name, required double chargeTotal}) {
    try {
      final t = totals;
      final exp = Money.exponent;
      final totalMinor = Money.toMinor(chargeTotal, exp);
      final tenders = <LedgerTender>[];
      var nonCash = 0;
      final lines = pay.payments;
      if (lines != null) {
        for (final p in lines) {
          if (p['method'] == PosPaymentMethod.cash) continue;
          final a = Money.toMinor((p['amount'] as num).toDouble(), exp);
          nonCash += a;
          tenders.add(LedgerTender('${p['method']}', a, approvalCode: p['approvalCode'] as String?, last4: p['last4'] as String?));
        }
        if (lines.any((p) => p['method'] == PosPaymentMethod.cash)) tenders.insert(0, LedgerTender('cash', totalMinor - nonCash));
      } else {
        tenders.add(LedgerTender(pay.method, totalMinor));
      }
      return LedgerSale.fromCart(
        key: key,
        storeId: storeId.value,
        createdAt: madeAt,
        exponent: exp,
        currency: Money.currency,
        discountMinor: Money.toMinor(t.discount, exp),
        taxMinor: Money.toMinor(t.tax, exp),
        totalMinor: totalMinor,
        tenders: tenders,
        customerId: selectedCustomer.value?.id,
        customerName: name,
        registerId: registerId.value,
        sessionId: sessionId.value,
        gramsByLine: {for (var i = 0; i < cartItems.length; i++) if (cartItems[i].byWeight) i: cartItems[i].quantity.value},
        items: [
          for (final c in cartItems)
            (
              name: c.receiptName,
              variantId: c.isCustom ? null : c.variant?.variantId,
              productId: c.isCustom ? null : c.product.productId,
              qty: c.byWeight ? 1 : c.quantity.value,
              unitMinor: Money.toMinor(c.unitPrice, exp),
              grossMinor: LedgerSale.grossOf(c.unitPrice, c.qtyFactor, exp),
              taxable: c.isTaxable,
              isCustom: c.isCustom,
            ),
        ],
      );
    } catch (e) {
      debugPrint('sale ledger: $e');
      return null; // the sale never waits on its ledger entry
    }
  }

  /// After a local sale: the shelf counts on the grid follow at once (from the device's own record), never from a server call.
  Future<void> _afterLocalSale(Set<String> productIds) async {
    try {
      final cs = _catalogSync;
      if (cs == null || productIds.isEmpty || !_usingLocalCatalog) return;
      final fresh = await cs.loadByProductIds(storeId.value, productIds);
      for (final p in fresh) {
        final i = allProducts.indexWhere((x) => x.productId == p.productId);
        if (i >= 0) allProducts[i] = p;
        final j = _localAll.indexWhere((x) => x.productId == p.productId);
        if (j >= 0) _localAll[j] = p;
      }
    } catch (e) {
      debugPrint('local stock refresh: $e');
    }
  }

  /// Snapshot of the receipt's inputs, so the receipt can be built later (inside the write transaction) without reading the live cart.
  ReceiptData Function(String number) _captureReceiptInputs(({List<Map<String, dynamic>>? payments, double? amountTendered, String? reference, String method}) pay, double chargeTotal,
      {required String? cashier, required DateTime madeAt, required String key}) {
    final entries = paymentEntries;
    final check = PosPaymentCheck.evaluate(chargeTotal, entries, exponent: Money.exponent);
    final cashEntries = entries.where((e) => e.method == PosPaymentMethod.cash).toList();
    final tenders = <({String method, double amount, String? reference})>[];
    var remaining = chargeTotal;
    for (final e in entries.where((e) => e.method != PosPaymentMethod.cash)) {
      tenders.add((method: e.method, amount: e.amount, reference: _giftRefFor(pay, e)));
      remaining -= e.amount;
    }
    if (cashEntries.isNotEmpty) tenders.add((method: PosPaymentMethod.cash, amount: remaining < 0 ? 0 : remaining, reference: null));
    final weighed = [for (final c in cartItems) c.byWeight ? (kg: c.quantity.value / 1000, perKg: c.unitPrice) : null];
    final lines = [for (final c in cartItems) (name: c.displayName, qty: c.byWeight ? 1 : c.quantity.value, unitPrice: c.byWeight ? c.lineTotal : c.unitPrice)];
    final cashTendered = cashEntries.isEmpty ? null : cashEntries.fold<double>(0, (a, e) => a + e.amount);
    final cfg = settings.value;
    final promoLabel = promoLines.isEmpty ? null : 'Promo: ${promoLines.map((l) => l.name).join(', ')}';
    final sub = subtotal, disc = discountValue, taxV = taxValue, taxLbl = taxLabel, fiscal = fiscalOn.value, cust = customerController.text, change = check.change;
    return (number) => ReceiptData.forOfflineSale(
          fiscalPending: fiscal, // G5.5
          provisionalNumber: number,
          madeAt: madeAt,
          settings: cfg,
          currency: Money.currency,
          exponent: Money.exponent,
          items: lines,
          weighed: weighed,
          subtotal: sub,
          discount: disc,
          discountLabel: promoLabel,
          taxLabel: taxV > 0 ? 'Tax ($taxLbl)' : null,
          tax: taxV,
          total: chargeTotal,
          payments: tenders,
          cashTendered: cashTendered,
          change: change,
          cashier: cashier,
          customer: cust,
          clientKey: key, // G4.9: the QR resolves to "syncing" until this sale reaches the server, then to its receipt
          showOfflineNote: false, // L1.1: every sale is written on the till first; the paper does not say OFFLINE (it still says "Fiscal pending" when it applies)
        );
  }

  String _onlineTenderName() => hasQrLine ? 'Raast QR' : giftCardLines.isNotEmpty ? 'Gift cards' : (redeemPointsEffective > 0 ? 'Paying with points' : (paymentEntries.any((e) => e.method == PosPaymentMethod.storeCredit) ? 'Store credit' : 'This coupon'));

  Future<void> completeSale() async {
    if (isChargingOrHolding.value) return; // double-submit protection: a second Charge while one is in flight does nothing
    lastOutcome.value = null;
    lastReceipt.value = null;
    lastSale.value = null;
    if (!hasItems) return;
    if (!_hasValidSession()) return;
    if (isCashUnderTendered) {
      CustomAppSnackbar.warning('Amount tendered is less than the total due.'.tr);
      return;
    }
    if (isDiscountBlocked) {
      CustomAppSnackbar.warning('Only managers can apply a discount.'.tr);
      return;
    }
    if (isDiscountInvalid) {
      CustomAppSnackbar.warning('The discount cannot be more than the subtotal.'.tr);
      return;
    }
    final customerIssue = customerSaleIssue;
    if (customerIssue != null) {
      CustomAppSnackbar.warning(customerIssue);
      return;
    }
    if (appliedCoupon.value != null && _rawDiscountInput > 0) {
      CustomAppSnackbar.warning('A coupon and a manual discount cannot be combined — remove one of them.'.tr);
      return;
    }
    if (promoNeedsManager && !_promoApproved) {
      final token = await _approval(reason: 'This sale\'s promotions take more off than the store allows. A manager must approve.', repository: _posRepo);
      if (token == null) return;
      _promoApproved = true;
    }
    var pay = _paymentPayload();
    isChargingOrHolding.value = true;
    try {
      // This checkout's identity — fixed on the first Charge tap, saved with the cart, reused on every retry and
      // after a crash/restart, so the same intent can never become two sales.
      _pendingKey ??= IdempotencyIntentStore.newKey();
      _pendingAt ??= DateTime.now();
      await persistNow(); // the in-flight key is on disk before anything else: after a crash the same Charge reuses it (never a second sale)

      if (_chargesLocally) {
        await _chargeLocally(pay);
        return;
      }
      // Online-only tenders (Raast QR, store credit, loyalty points): answer within ~1.5 s or say so — never hang.
      if (_hasOnlineOnlyTender && !await OnlineGate.available()) {
        CustomAppSnackbar.warning(OnlineRequiredException(_onlineTenderName()).message);
        _pendingKey = null;
        _pendingAt = null;
        return;
      }

      // Price it on the server first (when reachable) and charge THAT total with the settingsVersion it used.
      var chargeTotal = total;
      var version = settings.value?.settingsVersion;
      final q = await _quoteCart(version);
      if (q.code != null && q.code!.startsWith('COUPON_') && appliedCoupon.value != null) {
        // the coupon is no longer good for this cart (expired, limit reached, below the minimum spend now…): say why, drop it
        CustomAppSnackbar.error(q.message ?? 'This coupon can no longer be used.');
        appliedCoupon.value = null;
        _pendingKey = null;
        _pendingAt = null;
        return;
      }
      if (q.code != null && catalogSaleCodes.contains(q.code)) {
        // G4.5: the picked price book is no longer in force, or an option rule is broken: say so in words; nothing is charged
        CustomAppSnackbar.error(catalogErrorMessage(q.code, message: q.message));
        if (q.code == 'PRICE_BOOK_NOT_ACTIVE') setPriceBook(null);
        _pendingKey = null;
        _pendingAt = null;
        return;
      }
      if (q.quote != null) {
        version = q.quote!.settingsVersion;
        if (Money.toMinor(q.quote!.total) != Money.toMinor(total)) {
          // This device's prices / tax rate were out of date. Bring the cart in line with the server and let the
          // cashier see the new total BEFORE anyone is charged.
          _applyQuote(q.quote!);
          final ok = await _confirmNewTotal(q.quote!.total);
          if (!ok) {
            _pendingKey = null;
            _pendingAt = null;
            return;
          }
          chargeTotal = q.quote!.total;
          if (!PosPaymentCheck.evaluate(chargeTotal, paymentEntries, exponent: Money.exponent).covered) {
            CustomAppSnackbar.warning('The total changed — please re-enter the payment.'.tr);
            _pendingKey = null;
            _pendingAt = null;
            return;
          }
        }
      } else if (q.message != null) {
        // a business refusal (e.g. POS plan not active) — nothing to charge
        CustomAppSnackbar.error(q.message!);
        _pendingKey = null;
        _pendingAt = null;
        return;
      } // else: server unreachable → price with the cached settings; the sale goes through the offline queue if needed

      // Raast QR: the customer pays on the QR screen first; the sale is only sent once every QR line is CONFIRMED by the server.
      if (_qrLines(chargeTotal).isNotEmpty) {
        if (!await _collectQr(chargeTotal)) return;
        pay = _paymentPayload(chargeTotal: chargeTotal);
      }

      if (giftCardLines.isNotEmpty && !await _redeemGiftCards()) {
        return; // nothing was taken from any card; the checkout key stays so a retry is the same sale
      }

      final result = await _withApproval(
        (approver) => _sendSale(
          status: 'completed',
          clientTotal: chargeTotal,
          settingsVersion: version,
          clientCreatedAt: _pendingAt,
          idempotencyKey: _pendingKey,
          paymentMethod: pay.method,
          payments: pay.payments,
          amountTendered: pay.amountTendered,
          paymentReference: pay.reference,
          approver: approver,
        ),
      );
      if (result.queued) {
        // Receipt for the customer NOW, under the provisional number (the server assigns the real one at sync).
        final offline = await _offlineReceiptForQueued(pay, chargeTotal);
        _giftRedeemed.clear(); // the sale is saved: the cards keep what was taken
        clearSale();
        Get.back(); // close cart sheet
        _afterSalePrint(offline, hadCash: _paidWithCash(pay));
        lastReceipt.value = offline;
        lastOutcome.value = SaleOutcome.queuedOffline;
        CustomAppSnackbar.warning(
          'Sale saved on this device${offline != null ? ' as receipt ${offline.receiptNumber}' : ''} and will sync automatically — do not ring it up again.',
        );
        return;
      }
      if (!result.success) {
        CustomAppSnackbar.error(_saleError(result.message));
        if (_qrConfirmed.isNotEmpty) {
          CustomAppSnackbar.warning('The customer has paid by Raast but the sale could not be saved. Try Charge again — the same payment is used. If it keeps failing, ask a manager to check Needs attention.'.tr);
        }
        // A definite answer ends this checkout attempt; no answer at all (message null) keeps the key so the
        // retry is the SAME sale.
        if (result.message != null) {
          _pendingKey = null;
          _pendingAt = null;
          if (_giftRedeemed.isNotEmpty) await _giveBackGiftCards(); // a definite refusal: the cards get their money back
        }
        if ((result.message ?? '').toLowerCase().contains('does not match')) {
          await _loadSettings();
          await _loadProducts();
        }
        return;
      }
      final soldSale = result.sale;
      _giftRedeemed.clear();
      clearSale();
      lastSale.value = soldSale;
      Get.back(); // close cart sheet
      final receipt = soldSale == null ? null : ReceiptData.fromSale(soldSale, settings.value, isCopy: false, asciiSafeMoney: true);
      lastReceipt.value = receipt;
      lastOutcome.value = SaleOutcome.completed;
      CustomAppSnackbar.success('Sale completed!'.tr);
      if (receipt != null) {
        // G6.1: an authority logo in the fiscal block is fetched for the thermal print (at most 2 s; printed without it otherwise)
        final fl = receipt.fiscalLogoUrl;
        if (fl != null) {
          await Future.wait([ReceiptLogoStore.warm(fl, 58), ReceiptLogoStore.warm(fl, 80)]).timeout(const Duration(seconds: 2)).catchError((_) => <LogoBitmap?>[]);
        }
        _afterSalePrint(receipt, hadCash: _paidWithCash(pay));
      }
    } finally {
      isChargingOrHolding.value = false;
    }
  }

  /// Builds, stores and returns the provisional receipt of the sale that was just queued (null if it can't be — the
  /// sale itself is safe in the queue either way).
  Future<ReceiptData?> _offlineReceiptForQueued(({List<Map<String, dynamic>>? payments, double? amountTendered, String? reference, String method}) pay, double chargeTotal) async {
    try {
      final key = _pendingKey;
      if (key == null || !Get.isRegistered<PendingSaleSyncService>()) return null;
      final sync = Get.find<PendingSaleSyncService>();
      final number = await sync.provisionalNumberFor(key);
      if (number == null) return null;
      final entries = paymentEntries;
      final check = PosPaymentCheck.evaluate(chargeTotal, entries, exponent: Money.exponent);
      final cashEntries = entries.where((e) => e.method == PosPaymentMethod.cash).toList();
      final tenders = <({String method, double amount, String? reference})>[];
      // what each tender covered: non-cash exactly as entered, cash = the rest of the total (the overage is change)
      var remaining = chargeTotal;
      for (final e in entries.where((e) => e.method != PosPaymentMethod.cash)) {
        tenders.add((method: e.method, amount: e.amount, reference: _giftRefFor(pay, e)));
        remaining -= e.amount;
      }
      if (cashEntries.isNotEmpty) tenders.add((method: PosPaymentMethod.cash, amount: remaining < 0 ? 0 : remaining, reference: null));
      final receipt = ReceiptData.forOfflineSale(
        fiscalPending: fiscalOn.value, // G5.5
        provisionalNumber: number,
        madeAt: _pendingAt ?? DateTime.now(),
        settings: settings.value,
        currency: Money.currency,
        exponent: Money.exponent,
        items: [for (final c in cartItems) (name: c.displayName, qty: c.byWeight ? 1 : c.quantity.value, unitPrice: c.byWeight ? c.lineTotal : c.unitPrice)],
        weighed: [for (final c in cartItems) c.byWeight ? (kg: c.quantity.value / 1000, perKg: c.unitPrice) : null],
        subtotal: subtotal,
        discount: discountValue,
        taxLabel: taxValue > 0 ? 'Tax ($taxLabel)' : null,
        tax: taxValue,
        total: chargeTotal,
        payments: tenders,
        cashTendered: cashEntries.isEmpty ? null : cashEntries.fold<double>(0, (a, e) => a + e.amount),
        change: check.change,
        cashier: await AppPreferences.getPosEmployeeName(),
        customer: customerController.text,
        clientKey: key, // G4.9: the QR resolves to "syncing" until this sale reaches the server, then to its receipt
      );
      await sync.saveOfflineReceipt(key, receipt);
      return receipt;
    } catch (e) {
      debugPrint('offline receipt: $e');
      return null;
    }
  }

  bool _paidWithCash(({List<Map<String, dynamic>>? payments, double? amountTendered, String? reference, String method}) pay) =>
      pay.payments != null ? pay.payments!.any((p) => p['method'] == PosPaymentMethod.cash) : pay.method == PosPaymentMethod.cash;

  /// Auto-print + cash-drawer kick. Fire-and-forget: the sale is already saved, a printer problem only produces a notice.
  void _afterSalePrint(ReceiptData? receipt, {required bool hadCash}) {
    if (!Get.isRegistered<ThermalPrinterService>()) return;
    final printer = Get.find<ThermalPrinterService>();
    printer.onBackgroundFailure ??= (m) => CustomAppSnackbar.warning('@a0 (Reprint or share it from Orders.)'.trParams({'a0': m}));
    printer.afterSale(receipt: receipt, hadCash: hadCash);
  }

  /// Takes the server's current unit prices and tax rate into the cart/settings so the on-screen numbers equal its.
  void _applyQuote(PosQuote quote) {
    final byLine = quote.lines.length == cartItems.length; // the server answers line by line, in the cart's order
    for (var i = 0; i < cartItems.length; i++) {
      final item = cartItems[i];
      if (item.isCustom) continue;
      // G4.5: a line priced with options or a price book takes the server's unit price as is (the list price stays the variant's)
      if (byLine && quote.lines[i].priced) {
        item.serverUnitPrice = quote.lines[i].price;
        continue;
      }
      item.serverUnitPrice = null;
      final price = item.variant == null ? null : (byLine ? quote.lines[i].price : quote.unitPrices[item.variant!.variantId]);
      if (price != null && price != item.variant!.price) {
        cartItems[i] = CartItem(product: item.product, variant: item.variant!.withPrice(price), qty: item.quantity.value, modifiers: item.modifiers, bookUnitPrice: item.bookUnitPrice);
      }
    }
    final cur = settings.value;
    if (cur != null) settings.value = cur.withPricing(taxRate: quote.taxRate, settingsVersion: quote.settingsVersion);
    // L5: the server's promotions win over this till's copy of the list (it may be newer)
    cartItems.refresh();
    if (quote.promotions != null) {
      _serverPromosList = quote.promotions;
      _serverPromosSig = _cartSig();
    }
  }

  Future<bool> _confirmNewTotal(double newTotal) async {
    final ok = await Get.dialog<bool>(
      AlertDialog(
        title: Text('Total updated'.tr),
        content: Text('Prices or tax were updated since this device last loaded them.\n\nThe total is now @a0. Charge this amount?'.trParams({'a0': Money.format(newTotal)})),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: Text('Cancel'.tr)),
          TextButton(onPressed: () => Get.back(result: true), child: Text('Charge @a0'.trParams({'a0': Money.format(newTotal)}))),
        ],
      ),
      barrierDismissible: false,
    );
    return ok ?? false;
  }

  // ── G2.4: server calls with coupon / manager approval ─────────────────────
  // The extra named arguments are only passed when there is something to say, so a sale without a coupon or an approver is
  // exactly the call it always was.
  Future<({PosQuote? quote, String? message, String? code})> _quoteCart(int? version) {
    final coupon = _couponCodeEffective;
    final withPromos = _rawDiscountInput <= 0 && redeemValueMajor <= 0 && PromotionCache.shared.promotions.isNotEmpty ? true : null;
    if (coupon == null) {
      return _posRepo.quoteSale(
        storeId: storeId.value,
        items: _buildItems(),
        discountType: redeemValueMajor > 0 ? 'amount' : (isPercentDiscount.value ? 'percent' : 'amount'),
        discountValue: redeemValueMajor > 0 ? redeemValueMajor : _rawDiscountInput, // a redemption prices exactly like a flat discount
        settingsVersion: version,
        priceBookId: priceBook.value?.id,
        customerId: selectedCustomer.value?.id,
        applyPromotions: withPromos,
      );
    }
    return _posRepo.quoteSale(storeId: storeId.value, items: _buildItems(), settingsVersion: version, couponCode: coupon, priceBookId: priceBook.value?.id, customerId: selectedCustomer.value?.id, applyPromotions: withPromos);
  }

  Future<({bool success, PosSaleModel? sale, String? message, bool queued})> _sendSale({
    required String status,
    required double clientTotal,
    int? settingsVersion,
    DateTime? clientCreatedAt,
    String? idempotencyKey,
    required String paymentMethod,
    List<Map<String, dynamic>>? payments,
    double? amountTendered,
    String? paymentReference,
    String? approver,
    bool withCoupon = true,
  }) {
    final coupon = withCoupon ? _couponCodeEffective : null;
    final promos = status == 'held' ? null : _promoPayload;
    final promoOff = promos == null ? 0.0 : Money.fromMinor(promoLines.fold<int>(0, (n, l) => n + l.amountMinor));
    // G3.2: only a sale with a line the manager approved for expired stock carries the manager's token for it
    final expiredToken = cartItems.any((i) => i.sellExpired.value) ? _expiredApproverToken : null;
    final redeem = redeemPointsEffective;
    final name = customerController.text.trim().isEmpty ? 'Walk-in' : customerController.text.trim();
    // L2.3: if this sale ends up queued (connection lost mid-request) its ledger entry is computed from THIS cart, as for a local sale
    LedgerSale? ledgerFor(String key, DateTime at) => _ledgerEntry(
      (payments: payments, amountTendered: amountTendered, reference: paymentReference, method: paymentMethod),
      key: key, madeAt: at, name: name, chargeTotal: clientTotal,
    );
    _posRepo.nextSaleLedger = status == 'held' ? null : ledgerFor;
    if (coupon == null && approver == null && expiredToken == null && redeem == 0 && promos == null) {
      return _posRepo.createSale(
        storeId: storeId.value,
        sessionId: sessionId.value,
        registerId: registerId.value,
        employeeId: employeeId.value,
        items: _buildItems(),
        discountType: isPercentDiscount.value ? 'percent' : 'amount',
        discountValue: _rawDiscountInput,
        clientTotal: clientTotal,
        settingsVersion: settingsVersion,
        clientCreatedAt: clientCreatedAt,
        idempotencyKey: idempotencyKey,
        paymentMethod: paymentMethod,
        payments: payments,
        amountTendered: amountTendered,
        paymentReference: paymentReference,
        customerName: name,
        customerId: selectedCustomer.value?.id,
        notes: _buildNotes(),
        status: status,
        priceBookId: priceBook.value?.id,
      );
    }
    return _posRepo.createSale(
      storeId: storeId.value,
      sessionId: sessionId.value,
      registerId: registerId.value,
      employeeId: employeeId.value,
      items: _buildItems(),
      discountType: promos != null ? 'amount' : (coupon == null ? (isPercentDiscount.value ? 'percent' : 'amount') : null),
      discountValue: promos != null ? promoOff : (coupon == null ? _rawDiscountInput : null),
      promotions: promos,
      clientTotal: clientTotal,
      settingsVersion: settingsVersion,
      clientCreatedAt: clientCreatedAt,
      idempotencyKey: idempotencyKey,
      paymentMethod: paymentMethod,
      payments: payments,
      amountTendered: amountTendered,
      paymentReference: paymentReference,
      customerName: name,
      customerId: selectedCustomer.value?.id,
      notes: _buildNotes(),
      status: status,
      couponCode: coupon,
      approverToken: approver,
      expiredApproverToken: expiredToken,
      redeemPoints: redeem > 0 ? redeem : null,
      priceBookId: priceBook.value?.id,
    );
  }

  /// Sends the sale; when the server says a custom item needs a manager (it alone knows the store's limit), asks for a manager
  /// PIN once and sends it again with that manager's token. Nothing about the limit is decided on this device.
  Future<({bool success, PosSaleModel? sale, String? message, bool queued})> _withApproval(
    Future<({bool success, PosSaleModel? sale, String? message, bool queued})> Function(String? approver) send,
  ) async {
    var result = await send(_approverToken);
    if (!result.success && !result.queued && _posRepo.lastErrorCode == 'CUSTOM_ITEM_NEEDS_MANAGER') {
      final token = await ManagerApproval.request(reason: 'A manager must approve the custom item on this sale.', repository: _posRepo);
      if (token == null) return result;
      _approverToken = token;
      result = await send(token);
    }
    return result;
  }

  // ── G3.2: expired stock ───────────────────────────────────────────────────
  final RxBool isApprovingExpired = false.obs;

  /// The cashier asks to sell EXPIRED units of a line (the server said the sellable units do not cover the quantity). A manager types
  /// their PIN; their token rides with the sale and the line is marked. Online only — an offline sale is never sent `sellExpired`.
  Future<bool> approveSellExpired(CartItem item) async {
    if (isApprovingExpired.value || !_online) return false;
    final p = item.lotPreview.value;
    if (p == null || !p.needsExpiredOverride) return false;
    isApprovingExpired.value = true;
    try {
      final token = await _approval(reason: 'Selling expired stock needs a manager\'s approval.', repository: _posRepo);
      if (token == null) return false;
      _expiredApproverToken = token;
      item.sellExpired.value = true;
      _onCartEdited();
      return true;
    } finally {
      isApprovingExpired.value = false;
    }
  }

  /// Takes the approval back (the sale will then use only sellable units, or be refused for stock).
  void withdrawSellExpired(CartItem item) {
    item.sellExpired.value = false;
    _onCartEdited();
  }

  // ── G2.4: custom item ─────────────────────────────────────────────────────
  /// Adds a custom line. [price] is in the store's currency; the server re-prices, audits it and decides whether a manager must
  /// approve (at Charge). Guarded against a double tap.
  bool addCustomItem({required String name, required double price, int qty = 1, String taxCategory = 'standard', String note = ''}) {
    final n = name.trim();
    if (n.isEmpty || price <= 0 || qty < 1) return false;
    if (isAddingCustomItem.value) return false;
    isAddingCustomItem.value = true;
    try {
      cartItems.add(CartItem.custom(id: DateTime.now().microsecondsSinceEpoch.toString(), name: n, price: price, qty: qty, taxCategory: taxCategory, note: note.trim()));
      cartItems.refresh();
      return true;
    } finally {
      // released on the next frame, so a second tap on the same frame is swallowed
      Future.microtask(() => isAddingCustomItem.value = false);
    }
  }

  /// The total as the server prices a HELD sale: with no coupon applied.
  double get _totalIgnoringCoupon => PosTotals.compute(
        [for (final i in cartItems) (price: i.unitPrice, qty: i.qtyFactor, taxable: i.isTaxable)],
        exponent: Money.exponent,
        percentDiscount: isPercentDiscount.value,
        discountInput: appliedCoupon.value != null ? 0 : _rawDiscountInput,
        taxRate: taxRate,
      ).total;

  /// What resuming the last held sale said about its coupon (null = nothing to say). Shown as a message and kept for the UI / tests.
  final RxnString heldCouponNotice = RxnString();

  /// A held sale kept a coupon CODE: check it again now. Still good → applied; no longer valid → removed, with the reason and the new total.
  Future<void> _revalidateHeldCoupon(String code) async {
    heldCouponNotice.value = null;
    final err = await applyCoupon(code);
    if (err != null || appliedCoupon.value == null) {
      appliedCoupon.value = null;
      final msg = 'The coupon $code can no longer be used${err == null ? '' : ' — $err'}. The total is now ${Money.format(total)}.';
      heldCouponNotice.value = msg;
      CustomAppSnackbar.warning(msg);
    }
  }

  // ── G2.4: coupon ──────────────────────────────────────────────────────────
  /// Checks [code] with the server for this cart (a live check — coupons are online-only). Returns null on success, else the
  /// message to show. Ignored while a check is already running (double-submit protection).
  Future<String?> applyCoupon(String code) async {
    final c = code.trim();
    if (c.isEmpty) return 'Enter a coupon code';
    if (isApplyingCoupon.value) return null;
    if (!hasItems) return 'Add items before applying a coupon';
    if (_rawDiscountInput > 0) return 'Remove the discount first — a coupon and a discount cannot be combined';
    if (!_online) return 'Coupons need a connection to check — try again when online, or charge without it';
    isApplyingCoupon.value = true;
    try {
      final q = await OnlineGate.run('A coupon check', () => _posRepo.quoteSale(storeId: storeId.value, items: _buildItems(), settingsVersion: settings.value?.settingsVersion, couponCode: c, priceBookId: priceBook.value?.id, customerId: selectedCustomer.value?.id));
      if (q.quote?.coupon != null) {
        appliedCoupon.value = q.quote!.coupon;
        return null;
      }
      return q.message ?? 'That coupon could not be checked — try again';
    } on OnlineRequiredException catch (e) {
      return e.message; // answered within ~1.5 s: the server is not reachable — say so, never hang
    } finally {
      isApplyingCoupon.value = false;
    }
  }

  void removeCoupon() => appliedCoupon.value = null;

  // ── Hold sale ─────────────────────────────────────────────────────────────
  Future<void> holdSale() async {
    if (isChargingOrHolding.value) return;
    if (!hasItems) return;
    if (!_hasValidSession()) return;
    if (isDiscountBlocked) {
      CustomAppSnackbar.warning('Only managers can apply a discount.'.tr);
      return;
    }
    isChargingOrHolding.value = true;
    try {
      // a held sale keeps the coupon CODE (not a reservation): the server prices the held sale WITHOUT it, and the code is checked again
      // when the sale is resumed — so the total sent here is the one without the coupon
      final result = await _withApproval(
        (approver) => _sendSale(
          status: 'held',
          clientTotal: _totalIgnoringCoupon,
          settingsVersion: settings.value?.settingsVersion,
          paymentMethod: selectedPayment.value,
          approver: approver,
        ),
      );
      if (result.queued) {
        clearSale();
        Get.back();
        CustomAppSnackbar.warning('Held sale saved on this device and will sync automatically.'.tr);
        return;
      }
      if (!result.success) {
        CustomAppSnackbar.error(_friendlyError(result.message ?? ''));
        return;
      }
      clearSale();
      Get.back();
      CustomAppSnackbar.success('Sale held.'.tr);
    } finally {
      isChargingOrHolding.value = false;
    }
  }

  // ── Held sales ────────────────────────────────────────────────────────────
  void openHeldSales() => Get.toNamed(Routes.posHeldSales);

  /// A short tap in the hand (and the system click) when a scan put a line in the cart.
  void _scanFeedback() {
    HapticFeedback.mediumImpact();
    SystemSound.play(SystemSoundType.click);
  }

  // ── Barcode scan → add straight to cart ──────────────────────────────────
  /// How long the last scan took from the scanner's event to the line being in the cart (ms) — measured, shown by the acceptance test.
  int? lastScanMs;

  /// The weight question opened by the last scan of a weighed item without a weight (tests / keep-scanning await it).
  Future<void>? pendingWeightPrompt;

  Future<void> addProductByBarcode(String barcode) async {
    if (storeId.value.isEmpty || barcode.trim().isEmpty) return;
    final watch = Stopwatch()..start();
    final code = barcode.trim();
    if (_handleScaleLabel(code)) {
      lastScanMs = watch.elapsedMilliseconds;
      await pendingWeightPrompt;
      pendingWeightPrompt = null;
      return;
    }
    // 1) the catalogue already on this device: no network, so the line is added (and the feedback given) at once
    for (final p in (_usingLocalCatalog ? _localAll : allProducts)) {
      final v = p.variants.firstWhereOrNull((v) => (v.barcode ?? '') == code);
      if (v != null && v.soldByWeight) {
        await _askWeightAndAdd(p, v); // a weighed item's plain item code: ask the weight
        lastScanMs = watch.elapsedMilliseconds;
        return;
      }
      if (v != null) {
        addToCart(p, v); // sold out? addToCart warns / refuses as the store decided
        _scanFeedback();
        lastScanMs = watch.elapsedMilliseconds;
        return;
      }
    }
    isScanningBarcode.value = true;
    try {
      final product = await _posRepo.getProductByBarcode(
        storeId: storeId.value,
        barcode: barcode.trim(),
      );
      if (product == null) {
        CustomAppSnackbar.error('No product found for that barcode.'.tr);
        return;
      }
      addToCart(product, product.defaultVariant);
      _scanFeedback();
      lastScanMs = watch.elapsedMilliseconds;
    } finally {
      isScanningBarcode.value = false;
    }
  }

  // ── Resume a held sale into the cart ─────────────────────────────────────
  /// Rebuilds the cart from a held sale's own line items. Each
  /// `PosSaleItemModel` already carries a full snapshot (name/sku/image/
  /// price) taken by the backend at hold time, so a product missing from
  /// the currently-loaded catalog page (or since removed/edited) doesn't
  /// need to be silently dropped — a synthetic single-variant product is
  /// built from that snapshot instead, at the originally-held price.
  void resumeHeldSale(PosSaleModel sale) {
    clearSale();
    for (final item in sale.items) {
      final liveProduct = allProducts.firstWhereOrNull(
        (p) => p.productId == item.productId,
      );
      final product = liveProduct ?? _productFromSaleItemSnapshot(item);
      final variant = liveProduct != null
          ? liveProduct.variantById(item.variantId)
          : product.defaultVariant;
      final line = CartItem(
        product: product,
        variant: variant,
        qty: (variant?.soldByWeight == true) ? (item.qtyExact * 1000).round() : item.qty,
        modifiers: item.modifiers,
        // G4.5: the held price of a line priced with options or a book is the server's (re-priced when the sale is completed)
        serverUnitPrice: item.modifiers.isNotEmpty || item.basePriceMinor != null ? item.price : null,
      );
      cartItems.add(line);
      _lots.request(line);
    }
    cartItems.refresh();
    customerController.text = sale.customerName == 'Walk-in'
        ? ''
        : sale.customerName;
    if (sale.customerId != null && sale.customerId!.isNotEmpty) {
      selectedCustomer.value = CustomerModel(id: sale.customerId!, name: sale.customerName);
      saleCustomer.attach(PosCustomer(id: sale.customerId!, kind: 'pos', name: sale.customerName), null);
    }
    noteController.text = sale.notes;
    final held = sale.heldCouponCode;
    heldCouponNotice.value = null;
    if (held != null && held.isNotEmpty) unawaited(_revalidateHeldCoupon(held));
  }

  PosProductModel _productFromSaleItemSnapshot(PosSaleItemModel item) {
    // the line name carries the options ("Tea (Large)"); the cart adds them back from the line's modifiers
    final suffix = ChosenModifier.suffix(item.modifiers);
    return PosProductModel(
      productId: item.productId,
      name: suffix.isNotEmpty && item.name.endsWith(suffix) ? item.name.substring(0, item.name.length - suffix.length) : item.name,
      type: 'physical',
      image: item.image,
      categoryId: '',
      variants: [
        PosProductVariant(
          variantId: item.variantId ?? item.productId,
          sku: item.sku ?? '',
          price: item.price,
          // Stock is unknown from a sale snapshot — resuming bypasses the
          // normal inStock/addToCart gate anyway, so this is display-only.
          stock: item.qty,
          isDefault: true,
          images: item.image != null ? [item.image!] : const [],
        ),
      ],
    );
  }

  // ── Helpers ───────────────────────────────────────────────────────────────
  List<Map<String, dynamic>> _buildItems() {
    return cartItems
        .map(
          (c) => c.isCustom
              ? <String, dynamic>{
                  'isCustom': true,
                  'customName': c.product.name,
                  'taxCategory': c.taxCategory,
                  if (c.customNote.isNotEmpty) 'customNote': c.customNote,
                  'qty': c.quantity.value,
                  'unitPrice': c.unitPrice,
                }
              : {
            'productId': c.product.productId,
            if (c.variant != null) 'variantId': c.variant!.variantId,
            'qty': c.byWeight ? c.quantity.value / 1000 : c.quantity.value,
            // FIX-2b: the unit marker — the server decides it from the variant and stamps it on the stored line; this says what the till meant
            'soldBy': c.byWeight ? 'weight' : 'unit',
            if (c.byWeight) ...{'weightGrams': c.quantity.value, 'pricePerKgMinor': Money.toMinor(c.unitPrice)},
            if (c.sellExpired.value) 'sellExpired': true,
            if (c.modifiers.isNotEmpty) 'modifiers': ChosenModifier.toRequest(c.modifiers),
            // the price this till shows/charges — the server uses it only when the sale is replayed offline
            'unitPrice': c.unitPrice,
          },
        )
        .toList();
  }

  bool _hasValidSession() {
    if (sessionId.value.isEmpty) {
      CustomAppSnackbar.error(
        'No active session. Please open a register first.'.tr,
      );
      return false;
    }
    return true;
  }

  /// The words for a refused sale: the server's machine code first (G3.2 / G3.3 rules), else the older message matching.
  String _saleError(String? message) {
    final code = _posRepo.lastErrorCode;
    if (code == 'POS_APPROVAL_REQUIRED' || code == 'EXPIRED_LOT_APPROVAL_REQUIRED') {
      // the approval did not count (expired / not a manager): take it back so the cashier asks again
      for (final i in cartItems) {
        i.sellExpired.value = false;
      }
      _expiredApproverToken = null;
      return 'A manager must approve selling expired stock. Ask the manager again.';
    }
    if (code == 'CARD_APPROVAL_REQUIRED') return (message ?? '').trim().isNotEmpty ? message!.trim() : 'Enter the approval code from the card terminal slip.'; // G6.1: the server's words first
    if (code != null && customerCodes.contains(code)) return customerErrorMessage(code);
    if (code != null && catalogSaleCodes.contains(code)) return catalogErrorMessage(code, message: message);
    return _friendlyError(message ?? '');
  }

  /// G4.5: server codes of the price book / option rules of a sale (explained by [catalogErrorMessage]).
  static const catalogSaleCodes = {'PRICE_BOOK_NOT_ACTIVE', 'MODIFIER_REQUIRED', 'MODIFIER_TOO_MANY', 'MODIFIER_OPTION_UNKNOWN', 'MODIFIER_NOT_ON_PRODUCT', 'MODIFIER_GROUP_TWICE', 'PRICE_BELOW_ZERO'};

  /// Server codes of the store-credit / points rules of a sale (explained by [customerErrorMessage]).
  static const customerCodes = {
    'STORE_CREDIT_ONLINE_ONLY', 'CUSTOMER_REQUIRED', 'STORE_CREDIT_NOT_ENABLED', 'STORE_CREDIT_INSUFFICIENT',
    'LOYALTY_ONLINE_ONLY', 'LOYALTY_NOT_ENABLED', 'LOYALTY_WITH_DISCOUNT', 'LOYALTY_EXCEEDS_SALE', 'LOYALTY_INSUFFICIENT_POINTS',
  };

  String _friendlyError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('stock') || lower.contains('insufficient')) {
      return 'One or more items are out of stock.';
    }
    if (lower.contains('does not match')) return 'Prices or tax changed — the total was refreshed. Please review and charge again.';
    if (lower.contains('cannot be more than') || lower.contains('exceed')) return 'The discount or payment is more than allowed. Please check the amounts.';
    if (lower.contains('do not cover') || lower.contains('payments')) return 'The payments do not cover the total.';
    if (lower.contains('held') && lower.contains('open')) {
      return 'Cannot close register: there are held sales pending.';
    }
    return 'Something went wrong. Please try again.';
  }
}

/// One row of a split-tender payment being entered. For cash [amount] is what the customer hands over.
class SplitPaymentLine {
  SplitPaymentLine(String method) : method = method.obs;

  final RxString method;
  final TextEditingController amount = TextEditingController();
  final TextEditingController reference = TextEditingController();

  double get amountValue => double.tryParse(amount.text.trim()) ?? 0.0;

  void dispose() {
    amount.dispose();
    reference.dispose();
  }
}
