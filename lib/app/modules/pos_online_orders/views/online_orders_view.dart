import 'package:solvexo_pos/app/modules/pos/widgets/pos_lock_button.dart';
import 'package:solvexo_pos/app/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';
import 'package:solvexo_pos/app/data/models/pos/online_order_models.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/pos_scan_camera_view.dart';
import 'package:solvexo_pos/app/modules/pos_online_orders/controllers/online_orders_controller.dart';
import 'package:solvexo_pos/app/modules/pos_online_orders/views/online_order_detail_view.dart';
import 'package:solvexo_pos/app/data/services/push_service.dart';
import 'package:solvexo_pos/app/modules/pos/controllers/pos_bottom_nav_controller.dart';
import 'package:solvexo_pos/app/modules/pos_online_orders/views/orders_host.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// L3 — the Online orders list (a segment of the Orders tab): filter chips by stage, search by number / name / phone, scan the order QR, and the
/// copy's age ("as of 14:05") with the number of changes still waiting to be sent. Works offline.
class OnlineOrdersView extends StatelessWidget {
  OnlineOrdersView({super.key, OnlineOrdersController? controller}) : c = controller ?? (Get.isRegistered<OnlineOrdersController>() ? Get.find<OnlineOrdersController>() : Get.put(OnlineOrdersController()));
  final OnlineOrdersController c;

  static const typeFilters = [('all', 'All'), ('pickup', 'Pickup'), ('local_delivery', 'Local delivery'), ('ship', 'Courier')];
  static const filters = [('active', 'Open'), ('new', 'New'), ('preparing', 'Preparing'), ('ready', 'Ready'), ('out_for_delivery', 'Out'), ('done', 'Done')];

  Future<void> _open(OnlineOrder? o) async {
    if (o == null) {
      CustomAppSnackbar.warning(c.message.value ?? 'Order not found.');
      return;
    }
    await Get.to(() => OnlineOrderDetailView(orderId: o.id, controller: c));
    await c.load();
  }

  Future<void> _scan() async {
    final code = await Get.to<String>(() => PosScanCameraView(title: 'Scan the order QR'.tr));
    if (code == null || code.isEmpty) return;
    await _open(await c.find(code));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.s4, Space.s2, Space.s4, Space.s1),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      key: const Key('onlineSearch'),
                      textInputAction: TextInputAction.search,
                      style: t.body.copyWith(color: p.textPrimary),
                      decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded, color: p.textMuted), hintText: 'Order no., name or phone'.tr, isDense: true),
                      onChanged: (v) => c.query.value = v,
                      onSubmitted: (v) async {
                        if (c.shown.isEmpty && v.trim().isNotEmpty) await _open(await c.find(v));
                      },
                    ),
                  ),
                  const SizedBox(width: Space.s2),
                  IconButton(key: const Key('onlineScan'), tooltip: 'Scan the order QR'.tr, icon: const Icon(Icons.qr_code_scanner_rounded), onPressed: _scan),
                  const PosLockButton(),
                ]),
              ),
              SizedBox(
                height: 44,
                child: Obx(
                  () => ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: Space.s4),
                    children: [
                      for (final f in filters)
                        Padding(
                          padding: const EdgeInsets.only(right: Space.s2),
                          child: ChoiceChip(key: Key('onlineFilter_${f.$1}'), label: Text(f.$2), selected: c.filter.value == f.$1, onSelected: (_) => c.filter.value = f.$1),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                height: 44,
                child: Obx(
                  () => ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: Space.s4),
                    children: [
                      for (final f in typeFilters)
                        Padding(
                          padding: const EdgeInsets.only(right: Space.s2),
                          child: ChoiceChip(key: Key('onlineType_${f.$1}'), label: Text(f.$2), selected: c.typeFilter.value == f.$1, onSelected: (_) => c.typeFilter.value = f.$1),
                        ),
                    ],
                  ),
                ),
              ),
              _Status(c: c),
              Expanded(
                child: Obx(() {
                  if (c.loading.value) return const Center(child: CircularProgressIndicator());
                  final rows = c.shown;
                  if (AppPreferences.pinRequired && rows.isEmpty) {
                    return EmptyState(
                      key: const Key('onlinePinRequired'),
                      icon: Icons.lock_outline_rounded,
                      title: 'Enter your PIN to see online orders'.tr,
                      message: 'Orders load once someone signs in with a PIN on this till.'.tr,
                      actionLabel: 'Enter PIN',
                      onAction: () => Get.toNamed(Routes.posPinLogin),
                    );
                  }
                  return RefreshIndicator(
                    onRefresh: c.refreshData,
                    child: rows.isEmpty
                        ? LayoutBuilder(
                            builder: (_, box) => SingleChildScrollView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              child: ConstrainedBox(constraints: BoxConstraints(minHeight: box.maxHeight), child: EmptyState(key: Key('onlineEmpty'), icon: Icons.storefront_outlined, title: 'No online orders here'.tr, message: 'New orders from the website show up on their own.'.tr)),
                            ),
                          )
                        : ListView.separated(
                            key: const Key('onlineList'),
                            padding: const EdgeInsets.all(Space.s4),
                            itemCount: rows.length,
                            separatorBuilder: (_, __) => const SizedBox(height: Space.s2),
                            itemBuilder: (_, i) => _Card(o: rows[i], onTap: () => _open(rows[i])),
                          ),
                  );
                }),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.c});
  final OnlineOrdersController c;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Obx(() {
      final at = c.sync.lastSyncedAt.value;
      final waiting = c.sync.waiting.value;
      final fails = c.sync.failures.toList();
      final parts = [
        at == null ? (AppPreferences.pinRequired ? 'Waiting for a PIN' : 'Not synced yet') : 'As of ${localDate(DateFormat('d MMM HH:mm').format(at.toLocal()))}',
        if (waiting > 0) '$waiting change${waiting == 1 ? '' : 's'} waiting to sync',
      ];
      return Padding(
        padding: const EdgeInsets.fromLTRB(Space.s4, Space.s1, Space.s4, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(parts.join(' · '), key: const Key('onlineAsOf'), style: context.type.caption.copyWith(color: p.textMuted)),
          for (final f in fails)
            Padding(
              padding: const EdgeInsets.only(top: Space.s1),
              child: Row(children: [
                Icon(Icons.error_outline_rounded, size: 16, color: p.danger),
                const SizedBox(width: Space.s1),
                Expanded(child: Text(f, key: const Key('onlineFailure'), style: context.type.caption.copyWith(color: p.danger))),
                TextButton(onPressed: () => c.sync.failures.remove(f), child: Text('OK'.tr)),
              ]),
            ),
        ]),
      );
    });
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.o, required this.onTap});
  final OnlineOrder o;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final units = o.items.fold<int>(0, (s, i) => s + i.qty);
    return InkWell(
      key: Key('onlineOrder_${o.orderNumber}'),
      onTap: onTap,
      borderRadius: Radii.rMd,
      child: AppCard(
        radius: Radii.rMd,
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('#${o.orderNumber}', style: t.subtitle.copyWith(color: p.textPrimary)),
              const SizedBox(height: 2),
              Text('${o.customerName ?? 'Customer'} · ${o.typeLabel} · $units item${units == 1 ? '' : 's'}', style: t.caption.copyWith(color: p.textSecondary)),
              Text(o.isPaid ? 'Paid'.tr : (o.isPickup ? 'Pay at pickup'.tr : 'Cash on delivery'.tr), style: t.caption.copyWith(color: o.isPaid ? p.textMuted : p.warning)),
              if ((o.shipping?.trackingNumber ?? '').isNotEmpty)
                Text('${(o.shipping!.carrier ?? '').isEmpty ? 'Tracking'.tr : o.shipping!.carrier!} · ${o.shipping!.trackingNumber}', key: Key('tracking_${o.orderNumber}'), style: t.caption.copyWith(color: p.textSecondary)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(o.stageLabel(), key: Key('stage_${o.orderNumber}'), style: t.body.copyWith(color: o.stage == OnlineStage.newOrder ? p.accent : p.textPrimary)),
            if (o.queuedStage != null) Text('waiting to sync'.tr, style: t.caption.copyWith(color: p.warning)),
            Text('${o.currency ?? ''} ${o.total.toStringAsFixed(2)}'.trim(), style: t.caption.copyWith(color: p.textMuted)),
          ]),
        ]),
      ),
    );
  }
}

/// The in-app notice for orders that arrived since the last look — mounted once by the host (a snackbar, never a dialog that blocks a sale).
void listenForArrivals(OnlineOrderSyncService s) {
  ever<int>(s.arrivals, (_) {
    final n = s.lastArrivalCount.value;
    CustomAppSnackbar.success(n == 1 ? 'New online order' : '$n new online orders');
  });
}

/// A tapped "New online order #1234" push: Orders tab → Online orders → that order. Never throws; if the till is not on the shell yet it does
/// nothing (the badge and the list show the order anyway).
Future<void> openOrderFromPush(TillPush push) async {
  try {
    if (!Get.isRegistered<PosBottomNavController>()) return;
    Get.find<PosBottomNavController>().selectedIndex.value = PosBottomNavController.ordersTab;
    PosOrdersHost.segment.value = 1;
    final c = Get.isRegistered<OnlineOrdersController>() ? Get.find<OnlineOrdersController>() : Get.put(OnlineOrdersController());
    final ref = (push.orderNumber ?? '').isNotEmpty ? push.orderNumber! : (push.orderId ?? '');
    if (ref.isEmpty) return;
    final o = await c.find(ref);
    if (o == null) return;
    await Get.to(() => OnlineOrderDetailView(orderId: o.id, controller: c));
    await c.load();
  } catch (e) {
    debugPrint('open order from push: $e');
  }
}
