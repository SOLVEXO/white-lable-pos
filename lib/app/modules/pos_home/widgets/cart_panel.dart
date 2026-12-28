import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/data/services/pos_entitlement_service.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/deliver_order_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_customers/views/customer_widgets.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/pos_home_controller.dart';
import 'package:solvexo_pos/app/modules/pos_home/utils/cart_removal_undo.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/cart_lot_info.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/coupon_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/gift_card_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/custom_item_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/discount_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/price_book_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/hold_confirm_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/payment_sheet.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/money.dart';

/// The current sale as a receipt: header (count, clear), the lines (swipe to remove, +/− steppers), customer and
/// discount, totals, and the Hold / Charge actions. Used as the right-hand pane on tablets and inside the phone's
/// expandable cart sheet. Charge opens the payment sheet; Hold opens a confirm sheet — so the controller's own
/// `Get.back()` always pops that sheet, never the POS screen underneath.
class CartPanel extends StatelessWidget {
  const CartPanel({super.key, required this.c, this.cartIconKey, this.perforated = true, this.compact = false});
  final PosHomeController c;

  /// Phone sheet: the quick actions, price book, customer and discount scroll with the lines; totals and Hold / Charge stay pinned.
  final bool compact;

  /// Target of the fly-to-cart dot (tablet pane); on a phone the total pill carries it instead.
  final GlobalKey? cartIconKey;
  final bool perforated;

  @override
  Widget build(BuildContext context) {
    return ReceiptPanel(
      perforatedTop: perforated,
      perforatedBottom: perforated,
      header: _CartHeader(c: c, iconKey: cartIconKey),
      body: Obx(() {
        if (c.cartItems.isEmpty) {
          return EmptyState(icon: Icons.shopping_bag_outlined, title: 'Cart is empty'.tr, message: 'Tap a product to add it to the sale.'.tr);
        }
        final n = c.cartItems.length;
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(Space.s4, 0, Space.s4, Space.s3), // bottom gap: the last chip is never flush with the viewport edge
          itemCount: compact ? n + 1 : n,
          separatorBuilder: (_, __) => Divider(height: 1, color: context.palette.border),
          itemBuilder: (_, i) {
            if (i == n) return Padding(padding: const EdgeInsets.only(top: Space.s2), child: CartFooter(c: c, part: CartFooterPart.extras, inset: false));
            final item = c.cartItems[i];
            return CartLine(key: ObjectKey(item), c: c, item: item);
          },
        );
      }),
      footer: CartFooter(c: c, part: compact ? CartFooterPart.summary : CartFooterPart.all),
    );
  }
}

class _CartHeader extends StatelessWidget {
  const _CartHeader({required this.c, this.iconKey});
  final PosHomeController c;
  final GlobalKey? iconKey;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.s4, Space.s3, Space.s2, Space.s2),
      child: Row(
        children: [
          Container(
            key: iconKey,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: p.accentSoft, shape: BoxShape.circle),
            child: Icon(Icons.shopping_bag_outlined, size: 20, color: p.accentFg),
          ),
          const SizedBox(width: Space.s3),
          Expanded(child: Text('Current sale'.tr, style: context.type.title.copyWith(color: p.textPrimary))),
          Obx(
            () => c.itemCount == 0
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(right: Space.s1),
                    child: StatusBadge((c.itemCount == 1 ? '@a0 item' : '@a0 items').trParams({'a0': '${c.itemCount}'}), tone: StatusTone.accent),
                  ),
          ),
          Obx(() => OnlineOrderSyncService.supported && c.hasItems
              ? IconButton(
                  key: const Key('deliverCartButton'),
                  tooltip: 'Deliver to customer'.tr,
                  constraints: const BoxConstraints(minWidth: Space.minTouch, minHeight: Space.minTouch),
                  icon: Icon(Icons.local_shipping_outlined, color: p.textSecondary),
                  onPressed: () => DeliverOrderSheet.open(context, c),
                )
              : const SizedBox.shrink()),
          Obx(
            () => IconButton(
              key: const Key('clearCartButton'),
              tooltip: 'Clear cart'.tr,
              constraints: const BoxConstraints(minWidth: Space.minTouch, minHeight: Space.minTouch),
              icon: Icon(Icons.delete_outline_rounded, color: c.hasItems ? p.textSecondary : p.textMuted.withValues(alpha: 0.4)),
              onPressed: c.hasItems ? () => _confirmClear(context) : null,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await AppDialog.confirm(context, title: 'Clear the cart?'.tr, message: 'All items in this sale will be removed.'.tr, confirmLabel: 'Clear cart'.tr, destructive: true);
    if (ok) {
      CartRemovalUndo.of(c).invalidate();
      c.clearSale();
    }
  }
}

/// One cart line: swipe left to remove (with Undo), or use the stepper. Its `Obx` reads only this line's quantity.
class CartLine extends StatelessWidget {
  const CartLine({super.key, required this.c, required this.item});
  final PosHomeController c;
  final CartItem item;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final undo = CartRemovalUndo.of(c);
    return Dismissible(
      key: ObjectKey(item),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: Space.s5),
        color: p.dangerSoft,
        child: Icon(Icons.delete_outline_rounded, color: p.dangerFg),
      ),
      onDismissed: (_) => undo.remove(item),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s3),
        child: Obx(() {
          final qty = item.quantity.value;
          final variantLabel = item.product.hasMultipleVariants ? item.variant?.label : null;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.product.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.type.subtitle.copyWith(color: p.textPrimary)),
                        if (variantLabel != null && variantLabel.isNotEmpty) Text(variantLabel, style: context.type.caption.copyWith(color: p.textMuted)),
                        // G4.5: the options chosen for the line, and a line priced from the picked price book
                        if (item.modifiers.isNotEmpty)
                          Text(item.modifiers.map((m) => m.name).join(', '), key: Key('lineMods_${item.cartKey}'), style: context.type.caption.copyWith(color: p.textSecondary)),
                        if (item.bookUnitPrice != null && item.modifiers.isEmpty && item.serverUnitPrice == null)
                          Text('Price book · list @a0'.trParams({'a0': Money.format(item.listPrice)}), key: Key('lineBook_${item.cartKey}'), style: context.type.caption.copyWith(color: p.accentFg)),
                        if (item.isCustom)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text('Custom item${item.taxCategory == 'exempt' ? ' · tax exempt'.tr : ''}', key: const Key('customLineTag'), style: context.type.caption.copyWith(color: p.accentFg)),
                          ),
                        const SizedBox(height: 2),
                        Text((item.byWeight ? '@a0 per kg'.tr : '@a0 each'.tr).trParams({'a0': Money.format(item.unitPrice)}), style: context.type.amountSm.copyWith(color: p.textMuted)),
                      ],
                    ),
                  ),
                  const SizedBox(width: Space.s2),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(Money.format(item.lineTotal), style: context.type.amountMd.copyWith(color: p.textPrimary, fontWeight: FontWeight.w600)),
                      if (item.byWeight)
                        ActionChip(
                          key: Key('weightChip_${item.cartKey}'),
                          avatar: const Icon(Icons.scale_rounded, size: 16),
                          label: Text(item.qtyLabel),
                          onPressed: () => c.editWeight(item),
                        )
                      else
                      QuantityStepper(
                        key: ValueKey('stepper-${item.cartKey}'),
                        value: qty,
                        min: 0,
                        compact: true,
                        onChanged: (v) {
                          if (v > qty) {
                            c.increment(item);
                          } else if (qty <= 1) {
                            undo.remove(item); // the last unit: same as removing the line, with Undo
                          } else {
                            c.decrement(item);
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ),
              // G3.2: the lot this line is taken from, at the full width of the line (it has sentences, not just a number)
              CartLotInfo(c: c, item: item),
            ],
          );
        }),
      ),
    );
  }
}

/// Customer, discount, totals and the Hold / Charge buttons.
/// Which part of the cart footer to draw. On a phone the cart sheet scrolls the [extras] with the lines and pins only the [summary]
/// (totals + Hold / Charge), so the lines are never squeezed to nothing (G6.4); the tablet pane draws [all] as before.
enum CartFooterPart { all, extras, summary }

class CartFooter extends StatelessWidget {
  const CartFooter({super.key, required this.c, this.part = CartFooterPart.all, this.inset = true});
  final PosHomeController c;
  final CartFooterPart part;

  /// false when drawn inside the (already padded) line list.
  final bool inset;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return Padding(
      padding: inset ? const EdgeInsets.fromLTRB(Space.s4, Space.s2, Space.s4, Space.s4) : const EdgeInsets.only(bottom: Space.s2),
      child: Obx(() {
        final totals = c.totals;
        final blockedDiscount = c.isDiscountBlocked;
        final badDiscount = c.isDiscountInvalid;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (part != CartFooterPart.summary) ...[
            if (c.heldCouponNotice.value != null)
              Container(
                key: const Key('heldCouponNotice'),
                margin: const EdgeInsets.only(bottom: Space.s2),
                padding: const EdgeInsets.fromLTRB(Space.s3, Space.s2, Space.s1, Space.s2),
                decoration: BoxDecoration(color: p.warningSoft, borderRadius: Radii.rMd),
                child: Row(
                  children: [
                    Icon(Icons.sell_outlined, size: 18, color: p.warningFg),
                    const SizedBox(width: Space.s2),
                    Expanded(child: Text(c.heldCouponNotice.value!, style: t.caption.copyWith(color: p.warningFg))),
                    IconButton(key: const Key('heldCouponNoticeDismiss'), tooltip: 'Dismiss'.tr, constraints: const BoxConstraints(minWidth: 36, minHeight: 36), icon: Icon(Icons.close_rounded, size: 18, color: p.warningFg), onPressed: () => c.heldCouponNotice.value = null),
                  ],
                ),
              ),
            Row(
              children: [
                Expanded(child: _ActionChip(key: const Key('customItemButton'), icon: Icons.edit_note_rounded, label: 'Custom item'.tr, onPressed: c.isChargingOrHolding.value ? null : () => CustomItemSheet.open(c))),
                const SizedBox(width: Space.s2),
                Expanded(child: _ActionChip(key: const Key('couponButton'), icon: Icons.sell_rounded, label: c.appliedCoupon.value == null ? 'Coupon'.tr : c.appliedCoupon.value!.code, active: c.appliedCoupon.value != null, onPressed: (!c.hasItems || c.isChargingOrHolding.value) ? null : () => CouponSheet.open(c))),
                const SizedBox(width: Space.s2),
                Expanded(child: _ActionChip(key: const Key('discountSheetButton'), icon: Icons.percent_rounded, label: 'Discount'.tr, onPressed: (!c.hasItems || c.isChargingOrHolding.value) ? null : () => DiscountSheet.open(c))),
              ],
            ),
            const SizedBox(height: Space.s2),
            _ActionChip(key: const Key('giftCardButton'), icon: Icons.card_giftcard_rounded, label: c.giftCardLines.isEmpty ? 'Gift card'.tr : 'Gift card (@a0)'.trParams({'a0': '${c.giftCardLines.length}'}), active: c.giftCardLines.isNotEmpty, onPressed: c.isChargingOrHolding.value ? null : () => GiftCardSheet.open(c)),
            // G4.5: the price book of this sale (only when the store has any)
            if (c.priceBooks.isNotEmpty || c.priceBook.value != null) ...[
              const SizedBox(height: Space.s2),
              _ActionChip(
                key: const Key('priceBookButton'),
                icon: Icons.menu_book_rounded,
                label: c.priceBook.value == null ? 'Prices: normal'.tr : 'Prices: ${c.priceBook.value!.name}',
                active: c.priceBook.value != null,
                onPressed: c.isChargingOrHolding.value ? null : () => PriceBookSheet.open(c),
              ),
            ],
            const SizedBox(height: Space.s2),
            AppTextField(
              key: const Key('customerField'),
              label: 'Customer (optional)'.tr,
              hint: 'Walk-in'.tr,
              controller: c.customerController,
              prefixIcon: Icons.person_outline_rounded,
              onChanged: c.onCustomerTextChanged,
              suffix: IconButton(
                key: const Key('customerPickerButton'),
                tooltip: 'Choose a customer'.tr,
                constraints: const BoxConstraints(minWidth: Space.minTouch, minHeight: Space.minTouch),
                icon: Icon(Icons.person_search_rounded, color: p.accentFg),
                onPressed: c.openCustomerPicker,
              ),
            ),
            // G3.3: the chosen customer's store credit and points (own Obx: it reads the customer state, not the cart)
            Obx(() {
              final cust = c.saleCustomer.customer.value;
              if (cust == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: Space.s2),
                child: Align(alignment: Alignment.centerLeft, child: CustomerBalanceBadges(key: const Key('cartCustomerBadges'), customer: cust, cur: c.saleCustomer.cur.value)),
              );
            }),
            const SizedBox(height: Space.s2),
            Opacity(
              opacity: (c.isManager.value && c.appliedCoupon.value == null) ? 1 : 0.5,
              child: IgnorePointer(
                ignoring: !c.isManager.value || c.appliedCoupon.value != null, // a coupon and a discount cannot be combined
                child: AppTextField(
                  key: const Key('discountField'),
                  label: c.isManager.value ? (c.isPercentDiscount.value ? 'Discount (%)'.tr : 'Discount (@a0)'.trParams({'a0': c.currencySymbol.value})) : 'Discount (managers only)'.tr,
                  controller: c.discountController,
                  mono: true,
                  prefixIcon: Icons.sell_outlined,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => c.cartItems.refresh(),
                  suffix: TextButton(
                    key: const Key('discountTypeToggle'),
                    onPressed: c.toggleDiscountType,
                    style: TextButton.styleFrom(minimumSize: const Size(Space.minTouch, Space.minTouch), foregroundColor: p.accentFg),
                    child: Text(c.isPercentDiscount.value ? '%' : c.currencySymbol.value, style: t.amountMd.copyWith(color: p.accentFg, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
            ),
            if (blockedDiscount || badDiscount)
              Padding(
                padding: const EdgeInsets.only(top: Space.s1),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    blockedDiscount ? 'Only managers can apply a discount.' : 'The discount cannot be more than the subtotal.',
                    style: t.caption.copyWith(color: p.dangerFg),
                  ),
                ),
              ),
            ],
            if (part != CartFooterPart.extras) ...[
            const ReceiptDivider(),
            ReceiptRow('Subtotal', Money.format(totals.subtotal)),
            if (c.promoLines.isNotEmpty) ...[
              for (final l in c.promoLines) ReceiptRow('Promo: ${l.name}', '-${Money.format(Money.fromMinor(l.amountMinor))}', valueColor: p.successFg),
              if (c.appliedCoupon.value != null && totals.discount > Money.fromMinor(c.promoLines.fold<int>(0, (n, l) => n + l.amountMinor))) ReceiptRow('Coupon @a0'.trParams({'a0': c.appliedCoupon.value!.code}), '-${Money.format(totals.discount - Money.fromMinor(c.promoLines.fold<int>(0, (n, l) => n + l.amountMinor)))}', valueColor: p.successFg),
            ] else if (totals.discount > 0) ReceiptRow(c.appliedCoupon.value != null ? 'Coupon @a0'.trParams({'a0': c.appliedCoupon.value!.code}) : 'Discount'.tr, '-${Money.format(totals.discount)}', valueColor: p.successFg),
            if (totals.tax > 0) ReceiptRow('Tax (${c.taxLabel})', '+${Money.format(totals.tax)}'),
            const ReceiptDivider(padding: EdgeInsets.symmetric(vertical: Space.s2)),
            Row(
              children: [
                Expanded(child: Text('Total'.tr, style: t.subtitle.copyWith(color: p.textPrimary))),
                AmountText(Money.format(totals.total), style: t.amountLg),
              ],
            ),
            const SizedBox(height: Space.s3),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: AppButton(
                    key: const Key('holdButton'),
                    label: 'Hold'.tr,
                    icon: Icons.pause_rounded,
                    variant: AppButtonVariant.secondary,
                    onPressed: (!c.hasItems || c.isChargingOrHolding.value || blockedDiscount) ? null : () => HoldConfirmSheet.open(c),
                  ),
                ),
                const SizedBox(width: Space.s3),
                Expanded(
                  flex: 3,
                  child: AppButton(
                    key: const Key('chargeButton'),
                    label: _label(),
                    size: AppButtonSize.lg,
                    onPressed: (!c.hasItems || badDiscount || blockedDiscount || PosEntitlementService.isRestricted || c.isChargingOrHolding.value) ? null : () => PaymentSheet.open(c),
                  ),
                ),
              ],
            ),
            if (ServerCapabilities.advertises('exchanges'))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('cartExchangeButton'),
                icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                label: Text('These are for an exchange'.tr),
                onPressed: (!c.hasItems || c.isChargingOrHolding.value) ? null : c.startExchangeFromCart,
              ),
            ),
            ],
          ],
        );
      }),
    );
  }

  String _label() {
    if (!c.hasItems) return 'Add items';
    if (c.isDiscountInvalid) return 'Discount too large';
    return 'Charge @a0'.trParams({'a0': Money.format(c.total)});
  }
}


/// A compact tap target for the cart's quick actions (custom item / coupon / discount): the whole label always shows.
class _ActionChip extends StatelessWidget {
  const _ActionChip({super.key, required this.icon, required this.label, required this.onPressed, this.active = false});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onPressed != null;
    final fg = !enabled ? p.textMuted : (active ? p.accentFg : p.textPrimary);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: active ? p.accentSoft : p.fill,
        borderRadius: Radii.rMd,
        child: InkWell(
          borderRadius: Radii.rMd,
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: Space.minTouch),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.s2, vertical: Space.s2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 18, color: fg),
                    const SizedBox(width: 4),
                    Text(label, maxLines: 1, style: context.type.label.copyWith(color: fg)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
