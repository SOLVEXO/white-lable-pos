import 'package:solvexo_pos/utils/money.dart';
import 'package:solvexo_pos/app/modules/pos_orders/controllers/pos_orders_controller.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// One compact card (≈ 56 dp): sales / average / cash of the rows loaded so far, side by side — the old three tall cards cost a third of the screen.
class PosStatsRow extends StatelessWidget {
  final PosOrdersController controller;
  const PosStatsRow({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final sub = controller.hasMore
          ? (controller.serverTotal.value > 0
              ? '@a0 txns · @a1 of @a2 loaded'.trParams({'a0': '${controller.txnCount}', 'a1': '${controller.sales.length}', 'a2': '${controller.serverTotal.value}'})
              : '@a0 txns · more not loaded'.trParams({'a0': '${controller.txnCount}'}))
          : '@a0 txns'.trParams({'a0': '${controller.txnCount}'});
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.s4, vertical: Space.s2),
        child: AppCard(
          padding: const EdgeInsets.symmetric(horizontal: Space.s3, vertical: Space.s2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 5, child: _Stat(label: 'Sales (loaded)'.tr, value: Money.format(controller.totalSales), sub: sub)),
              const SizedBox(width: Space.s2),
              Expanded(flex: 3, child: _Stat(label: 'Avg (loaded)'.tr, value: Money.format(controller.avgTransaction))),
              const SizedBox(width: Space.s2),
              Expanded(flex: 3, child: _Stat(label: 'Cash (loaded)'.tr, value: Money.format(controller.cashTotal))),
            ],
          ),
        ),
      );
    });
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final String value;
  final String? sub;
  const _Stat({required this.label, required this.value, this.sub});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption.copyWith(color: p.textSecondary)),
        FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: AmountText(value, style: context.type.amountMd, color: p.textPrimary, animate: false)),
        if (sub != null) Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.caption.copyWith(color: p.textMuted)),
      ],
    );
  }
}
