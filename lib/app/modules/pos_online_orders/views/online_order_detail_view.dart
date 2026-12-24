import 'package:solvexo_pos/app/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';
import 'package:solvexo_pos/app/data/models/pos/online_order_models.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/manager_approval_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_inventory/views/inv_widgets.dart';
import 'package:solvexo_pos/app/modules/pos_online_orders/controllers/online_orders_controller.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// L3 — one online order: who, what, where, the steps of its flow (each a button), the packing slip, cancel and return.
class OnlineOrderDetailView extends StatefulWidget {
  const OnlineOrderDetailView({super.key, required this.orderId, required this.controller});
  final String orderId;
  final OnlineOrdersController controller;

  @override
  State<OnlineOrderDetailView> createState() => _OnlineOrderDetailViewState();
}

class _OnlineOrderDetailViewState extends State<OnlineOrderDetailView> {
  OnlineOrdersController get c => widget.controller;

  OnlineOrder? get order => c.all.firstWhereOrNull((o) => o.id == widget.orderId);

  Future<void> _step(OnlineOrder o, OnlineStage s) async {
    String? collect;
    if ((s == OnlineStage.handedOver || s == OnlineStage.delivered) && !o.isPaid) {
      collect = await _askCollect(o);
      if (collect == null) return;
    }
    Map<String, String>? tracking;
    if (o.isCourier && s == OnlineStage.outForDelivery) {
      tracking = await _askTracking(o);
      if (tracking == null) return;
    }
    final r = await c.go(o, s, collectMethod: collect, tracking: tracking);
    if (!mounted) return;
    if (r.result == StageResult.refused || r.result == StageResult.needsInternet) CustomAppSnackbar.error(r.message ?? 'Not done.');
  }

  /// Courier name and tracking number: both optional (an empty answer ships without them).
  Future<Map<String, String>?> _askTracking(OnlineOrder o) async {
    final carrier = TextEditingController();
    final number = TextEditingController();
    final ok = await Get.dialog<bool>(
      AlertDialog(
        key: const Key('trackingDialog'),
        title: Text('Ship #@a0'.trParams({'a0': o.orderNumber})),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(key: const Key('trackingCarrier'), controller: carrier, decoration: InputDecoration(labelText: 'Courier name (optional)'.tr)),
          TextField(key: const Key('trackingNumber'), controller: number, decoration: InputDecoration(labelText: 'Tracking number (optional)'.tr)),
        ]),
        actions: [TextButton(onPressed: () => Get.back(result: false), child: Text('Cancel'.tr)), TextButton(key: const Key('trackingConfirm'), onPressed: () => Get.back(result: true), child: Text('Mark shipped'.tr))],
      ),
    );
    final out = <String, String>{if (carrier.text.trim().isNotEmpty) 'carrier': carrier.text.trim(), if (number.text.trim().isNotEmpty) 'trackingNumber': number.text.trim()};
    carrier.dispose();
    number.dispose();
    return ok == true ? out : null;
  }

  Future<String?> _askCollect(OnlineOrder o) => Get.dialog<String>(
    AlertDialog(
      key: const Key('collectDialog'),
      title: Text('Collect the payment'.tr),
      content: Text('This order is not paid yet. Collect ${o.currency ?? ''} ${o.total.toStringAsFixed(2)} before handing it over.'),
      actions: [
        TextButton(onPressed: () => Get.back(), child: Text('Cancel'.tr)),
        TextButton(key: const Key('collectCash'), onPressed: () => Get.back(result: 'cash'), child: Text('Cash received'.tr)),
        TextButton(key: const Key('collectCard'), onPressed: () => Get.back(result: 'card'), child: Text('Card received'.tr)),
      ],
    ),
  );

  Future<void> _cancel(OnlineOrder o) async {
    final reasonCtl = TextEditingController();
    final ok = await Get.dialog<bool>(
      AlertDialog(
        title: Text('Cancel #@a0?'.trParams({'a0': o.orderNumber})),
        content: TextField(key: const Key('cancelReason'), controller: reasonCtl, decoration: InputDecoration(labelText: 'Why is it cancelled?'.tr)),
        actions: [TextButton(onPressed: () => Get.back(result: false), child: Text('Keep it'.tr)), TextButton(key: const Key('cancelConfirm'), onPressed: () => Get.back(result: true), child: Text('Cancel order'.tr))],
      ),
    );
    if (ok != true || reasonCtl.text.trim().isEmpty) return;
    var r = await c.go(o, OnlineStage.cancelled, reason: reasonCtl.text.trim());
    if (r.result == StageResult.refused && (r.message ?? '').toLowerCase().contains('manager')) {
      final token = await ManagerApproval.request(reason: 'Cancelling an online order needs a manager.');
      if (token == null) return;
      r = await c.go(o, OnlineStage.cancelled, reason: reasonCtl.text.trim(), approverToken: token);
    }
    if (r.result != StageResult.sent) {
      CustomAppSnackbar.error(r.message ?? 'The order was not cancelled.');
    } else {
      CustomAppSnackbar.success(r.message ?? 'Order cancelled');
    }
  }

  Future<void> _print(OnlineOrder o) async {
    final err = await c.printPackingSlip(o);
    if (err == null) {
      CustomAppSnackbar.success('Packing slip printed'.tr);
    } else {
      CustomAppSnackbar.error(err);
    }
  }

  Future<void> _return(OnlineOrder o) async {
    final qty = <String, int>{};
    final refundTo = (o.paymentType == 'cash_on_delivery' || o.paymentType == 'manual').obs;
    final restock = true.obs;
    final go = await Get.dialog<bool>(
      AlertDialog(
        key: const Key('returnDialog'),
        title: Text('Return from #@a0'.trParams({'a0': o.orderNumber})),
        content: StatefulBuilder(
          builder: (ctx, set) => SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final i in o.items.where((i) => i.returnable > 0))
                Row(children: [
                  Expanded(child: Text('@a0 (@a1 left)'.trParams({'a0': i.name, 'a1': '${i.returnable}'}))),
                  IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: () => set(() => qty[i.itemId] = ((qty[i.itemId] ?? 0) - 1).clamp(0, i.returnable))),
                  Text('${qty[i.itemId] ?? 0}', key: Key('retQty_${i.itemId}')),
                  IconButton(key: Key('retPlus_${i.itemId}'), icon: const Icon(Icons.add_circle_outline), onPressed: () => set(() => qty[i.itemId] = ((qty[i.itemId] ?? 0) + 1).clamp(0, i.returnable))),
                ]),
              const SizedBox(height: Space.s2),
              Text(refundTo.value ? 'Refund in cash from the drawer'.tr : 'Refund to the original payment (needs internet)'.tr),
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Get.back(result: false), child: Text('Cancel'.tr)), TextButton(key: const Key('returnConfirm'), onPressed: () => Get.back(result: true), child: Text('Return'.tr))],
      ),
    );
    if (go != true || qty.values.every((v) => v == 0)) return;
    final token = await ManagerApproval.request(reason: 'Returning an online order needs a manager.');
    if (token == null) return;
    final sessionId = await AppPreferences.getPosSessionId();
    final r = await c.returnItems(o, qty, refundTo: refundTo.value ? 'cash' : 'original', sessionId: sessionId, approverToken: token, restock: restock.value);
    if (r.ok) {
      CustomAppSnackbar.success(r.message ?? 'Returned');
    } else {
      CustomAppSnackbar.error(r.message ?? 'The return was not made.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return Obx(() {
      final o = order;
      if (o == null) return InvScaffold(title: 'Order'.tr, body: Center(child: Text('This order is no longer on the till.'.tr)));
      final stage = o.queuedStage ?? o.stage;
      return InvScaffold(
        title: '#${o.orderNumber}',
        maxWidth: 700,
        body: ListView(key: const Key('onlineDetail'), padding: const EdgeInsets.all(Space.s4), children: [
          AppCard(
            radius: Radii.rMd,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${o.stageLabel(stage)} · ${o.typeLabel}', key: const Key('detailStage'), style: t.title.copyWith(color: p.textPrimary)),
              if (o.queuedStage != null) Text('This change is waiting to sync.'.tr, style: t.caption.copyWith(color: p.warning)),
              const SizedBox(height: Space.s2),
              Text(o.customerName ?? 'Customer'.tr, style: t.body.copyWith(color: p.textPrimary)),
              if ((o.customerPhone ?? '').isNotEmpty) Text(o.customerPhone!, style: t.caption.copyWith(color: p.textSecondary)),
              if (!o.isPickup && (o.address ?? '').isNotEmpty) Text(o.address!, style: t.caption.copyWith(color: p.textSecondary)),
              if (o.isPickup && (o.pickupLocationName ?? '').isNotEmpty) Text('Pickup at @a0'.trParams({'a0': '${o.pickupLocationName}'}), style: t.caption.copyWith(color: p.textSecondary)),
              if (o.createdAt != null) Text('Placed ${localDigits(DateFormat('d MMM HH:mm').format(o.createdAt!.toLocal()))}', style: t.caption.copyWith(color: p.textMuted)),
            ]),
          ),
          if (o.shipping != null) ...[
            const SizedBox(height: Space.s3),
            AppCard(
              key: const Key('shippingCard'),
              radius: Radii.rMd,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Shipping'.tr, style: t.subtitle.copyWith(color: p.textPrimary)),
                if ((o.shipping!.carrier ?? '').isNotEmpty) Text('Courier: @a0'.trParams({'a0': '${o.shipping!.carrier}'}), key: const Key('shipCarrier'), style: t.body.copyWith(color: p.textPrimary)),
                if ((o.shipping!.trackingNumber ?? '').isNotEmpty) SelectableText('Tracking number: ${o.shipping!.trackingNumber}', key: const Key('shipNumber'), style: t.body.copyWith(color: p.textPrimary)),
                if (o.shipping!.shippedAt != null) Text('Shipped ${localDigits(DateFormat('d MMM HH:mm').format(o.shipping!.shippedAt!.toLocal()))}${(o.shipping!.shippedBy ?? '').isNotEmpty ? ' by ${o.shipping!.shippedBy}' : ''}', key: const Key('shipWhen'), style: t.caption.copyWith(color: p.textSecondary)),
              ]),
            ),
          ],
          const SizedBox(height: Space.s3),
          AppCard(
            radius: Radii.rMd,
            child: Column(children: [
              for (final i in o.items) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [Expanded(child: Text('${i.qty} × ${i.name}${i.returnedQty > 0 ? ' (${i.returnedQty} returned)' : ''}')), Text(i.total.toStringAsFixed(2))])),
              const Divider(),
              if (o.shippingFee > 0) Row(children: [Expanded(child: Text('Delivery'.tr)), Text(o.shippingFee.toStringAsFixed(2))]),
              Row(children: [Expanded(child: Text(o.isPaid ? 'Total (paid)'.tr : 'Total due'.tr, style: t.subtitle)), Text('${o.currency ?? ''} ${o.total.toStringAsFixed(2)}'.trim(), style: t.subtitle)]),
            ]),
          ),
          const SizedBox(height: Space.s4),
          for (final s in o.nextStages.take(1))
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s2),
              child: AppButton(key: Key('step_${s.wire}'), label: 'Mark @a0'.trParams({'a0': o.stageLabel(s).toLowerCase()}), onPressed: c.busy.value ? null : () => _step(o, s)),
            ),
          if (o.nextStages.length > 1)
            Wrap(spacing: Space.s2, children: [for (final s in o.nextStages.skip(1)) OutlinedButton(key: Key('skip_${s.wire}'), onPressed: c.busy.value ? null : () => _step(o, s), child: Text('Skip to @a0'.trParams({'a0': o.stageLabel(s).toLowerCase()})))]),
          const SizedBox(height: Space.s2),
          AppButton(key: const Key('printSlip'), label: 'Print packing slip'.tr, variant: AppButtonVariant.secondary, icon: Icons.print_outlined, onPressed: () => _print(o)),
          if (!o.stage.isFinished) ...[const SizedBox(height: Space.s2), AppButton(key: const Key('cancelOrder'), label: 'Cancel order'.tr, variant: AppButtonVariant.ghost, onPressed: c.busy.value ? null : () => _cancel(o))],
          if ((o.stage == OnlineStage.handedOver || o.stage == OnlineStage.delivered) && o.isPaid && o.items.any((i) => i.returnable > 0)) ...[
            const SizedBox(height: Space.s2),
            AppButton(key: const Key('returnOrder'), label: 'Return items'.tr, variant: AppButtonVariant.secondary, icon: Icons.assignment_return_outlined, onPressed: c.busy.value ? null : () => _return(o)),
          ],
        ]),
      );
    });
  }
}
