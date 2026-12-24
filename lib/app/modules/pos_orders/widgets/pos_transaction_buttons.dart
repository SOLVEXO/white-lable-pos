import 'package:get/get.dart';
import 'package:flutter/material.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// The two quick actions on a sale card, as small icon buttons (receipt, and return / void when allowed): the card stays one short row.
class PosTransactionButtons extends StatelessWidget {
  final VoidCallback onReceipt;
  final VoidCallback? onReturn;

  const PosTransactionButtons({super.key, required this.onReceipt, this.onReturn});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const Key('saleReceiptButton'),
          tooltip: 'Receipt'.tr,
          constraints: const BoxConstraints(minWidth: Space.minTouch, minHeight: Space.minTouch),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          onPressed: onReceipt,
          icon: Icon(Icons.receipt_long_outlined, size: IconSizes.md, color: p.textSecondary),
        ),
        if (onReturn != null)
          IconButton(
            key: const Key('saleReturnButton'),
            tooltip: 'Return / void'.tr,
            constraints: const BoxConstraints(minWidth: Space.minTouch, minHeight: Space.minTouch),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            onPressed: onReturn,
            icon: Icon(Icons.undo_rounded, size: IconSizes.md, color: p.dangerFg),
          ),
      ],
    );
  }
}
