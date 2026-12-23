import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/modules/pos_catalog_admin/controllers/catalog_admin_controllers.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// P2: "Generate missing barcodes" — counts the items without a barcode first, the owner confirms that number, then it is applied.
Future<void> showBulkBarcodeSheet(BuildContext context, {BulkBarcodeController? controller}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => BulkBarcodeSheet(controller: controller ?? BulkBarcodeController()),
  );
}

class BulkBarcodeSheet extends StatefulWidget {
  const BulkBarcodeSheet({super.key, required this.controller});
  final BulkBarcodeController controller;
  @override
  State<BulkBarcodeSheet> createState() => _BulkBarcodeSheetState();
}

class _BulkBarcodeSheetState extends State<BulkBarcodeSheet> {
  BulkBarcodeController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.preview();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(Space.s4, Space.s1, Space.s4, Space.s4 + MediaQuery.viewInsetsOf(context).bottom),
        child: Obx(() {
          final n = c.count.value;
          final done = c.generated.value;
          final err = c.error.value;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Generate missing barcodes'.tr, style: t.title.copyWith(color: p.textPrimary)),
              const SizedBox(height: Space.s2),
              if (c.busy.value && n == null) Text('Counting items…'.tr, key: const Key('bulkBarcodeCounting'), style: t.body.copyWith(color: p.textSecondary))
              else if (done != null && (n ?? 0) == 0)
                Text('Done: $done ${done == 1 ? 'item now has' : 'items now have'} a barcode.', key: const Key('bulkBarcodeDone'), style: t.body.copyWith(color: p.textPrimary))
              else if (n == 0)
                Text('Every item already has a barcode.'.tr, key: const Key('bulkBarcodeNone'), style: t.body.copyWith(color: p.textPrimary))
              else if (n != null) ...[
                Text('$n ${n == 1 ? 'item has' : 'items have'} no barcode.', key: const Key('bulkBarcodeCount'), style: t.body.copyWith(color: p.textPrimary)),
                const SizedBox(height: Space.s1),
                Text('Each gets its own store-only EAN-13 (starts with 2). Items that already have a barcode are never changed.'.tr, style: t.caption.copyWith(color: p.textSecondary)),
                if (done != null) Text('@a0 generated so far.'.trParams({'a0': '$done'}), style: t.caption.copyWith(color: p.textSecondary)),
              ],
              if (err != null) ...[const SizedBox(height: Space.s2), Text(err, key: const Key('bulkBarcodeError'), style: t.caption.copyWith(color: p.dangerFg))],
              const SizedBox(height: Space.s3),
              if (n != null && n > 0)
                AppButton(key: const Key('bulkBarcodeApply'), label: 'Generate for $n ${n == 1 ? 'item' : 'items'}', loading: c.busy.value, onPressed: c.busy.value ? null : c.apply)
              else if (err != null && n == null)
                AppButton(key: const Key('bulkBarcodeRetry'), label: 'Try again'.tr, variant: AppButtonVariant.secondary, onPressed: c.busy.value ? null : c.preview),
              const SizedBox(height: Space.s2),
              AppButton(key: const Key('bulkBarcodeClose'), label: 'Close'.tr, variant: AppButtonVariant.ghost, onPressed: () => Navigator.of(context).pop()),
            ],
          );
        }),
      ),
    );
  }
}
