import 'package:solvexo_pos/app/l10n/app_locale.dart';
import 'package:solvexo_pos/utils/money.dart';
import 'package:solvexo_pos/utils/receipt_data.dart' show displayReceiptRef;
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/modules/pos_orders/controllers/pos_orders_controller.dart';
import 'package:solvexo_pos/app/modules/pos_orders/widgets/pos_payment_badge.dart';
import 'package:solvexo_pos/app/modules/pos_orders/widgets/pos_status_badge.dart';
import 'package:solvexo_pos/app/modules/pos_orders/widgets/pos_transaction_buttons.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

class PosTransactionCard extends StatelessWidget {
  final PosSaleModel sale;
  final PosOrdersController controller;

  const PosTransactionCard({
    super.key,
    required this.sale,
    required this.controller,
  });

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final isProcessing = controller.processingId.value == sale.id;
      final p = context.palette;

      return AppCard(
        onTap: () => controller.openSaleDetail(sale),
        padding: const EdgeInsets.symmetric(horizontal: Space.s3, vertical: Space.s2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _topRow(context),
            const SizedBox(height: Space.s1),
            // the badges / name / time on the left, the two quick actions (receipt, return) on the right — one row, not a stacked button bar
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: _metaRow(context)),
                if (isProcessing)
                  SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: p.accentFg))
                else
                  PosTransactionButtons(
                    onReceipt: () => Get.toNamed(Routes.posSaleDetail, arguments: sale.id),
                    // ONE refund/void path: the Return flow (credit note, approval rules; the server decides who may do what).
                    onReturn: (sale.canRefund || sale.canVoid) ? () => Get.toNamed(Routes.posReturn, arguments: sale.id) : null,
                  ),
              ],
            ),
            if (sale.items.isNotEmpty) _itemsPreview(context),
          ],
        ),
      );
    });
  }

  Widget _topRow(BuildContext context) {
    final p = context.palette;
    final other = sale.customerNumber;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                sale.saleNumber.isNotEmpty
                    ? sale.saleNumber
                    : '#${sale.id.length > 8 ? sale.id.substring(sale.id.length - 8) : sale.id}',
                style: context.type.subtitle.copyWith(color: p.accentFg, fontWeight: FontWeight.w700),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (other != null)
                Text(
                  '${'Receipt'.tr} ${displayReceiptRef(other)}',
                  key: const Key('customerNumber'),
                  style: context.type.caption.copyWith(color: p.textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
        const SizedBox(width: Space.s3),
        Flexible(
          child: AmountText(
            Money.format(sale.total),
            style: context.type.amountMd,
            color: p.textPrimary,
            animate: false,
            alignment: MainAxisAlignment.end,
          ),
        ),
      ],
    );
  }

  Widget _metaRow(BuildContext context) {
    final p = context.palette;
    final timeStr = localDate(DateFormat('h:mm a').format(sale.createdAt.toLocal()));
    final who = sale.customerName.isEmpty || sale.customerName == 'Walk-in' ? 'Walk-in'.tr : sale.customerName;
    return Wrap(
      spacing: Space.s2,
      runSpacing: Space.s1,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        PosPaymentBadge(method: sale.paymentMethod),
        PosStatusBadge(status: sale.status),
        Text('$who · $timeStr', style: context.type.caption.copyWith(color: p.textSecondary)),
      ],
    );
  }

  /// One line: the first item (and how many more) — the full list is on the receipt.
  Widget _itemsPreview(BuildContext context) {
    final p = context.palette;
    final first = sale.items.first;
    final more = sale.items.length - 1;
    return Padding(
      padding: const EdgeInsets.only(top: Space.s1),
      child: Row(children: [
        Expanded(child: Text(first.isWeighed ? '${first.name} ${first.qtyExact.toStringAsFixed(3)} kg' : '${first.name} ×${first.qty}', maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption.copyWith(color: p.textMuted))),
        if (more > 0) Text('+@a0 more'.trParams({'a0': '$more'}), style: context.type.caption.copyWith(color: p.textMuted)),
      ]),
    );
  }
}
