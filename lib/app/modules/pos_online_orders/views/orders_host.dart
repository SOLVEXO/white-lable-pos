import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/modules/pos_online_orders/views/online_orders_view.dart';
import 'package:solvexo_pos/app/modules/pos_orders/views/pos_orders_view.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// The Orders tab. When the server supports online orders (capability `onlineOrders`) a two-part switch at the bottom of the tab chooses between the
/// till's own sales ("Sales", the screen as it always was) and "Online orders" (with the number of new ones). Without the capability it IS the sales
/// screen, unchanged.
class PosOrdersHost extends StatelessWidget {
  PosOrdersHost({super.key});

  static final RxInt segment = 0.obs;
  final _sales = PosOrdersView();
  final _onlineHolder = <OnlineOrdersView>[];

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final enabled = ServerCapabilities.releaseTwo.value == true && ServerCapabilities.features.contains('onlineOrders') && OnlineOrderSyncService.maybe != null;
      if (!enabled) return _sales;
      final s = OnlineOrderSyncService.maybe!;
      final p = context.palette;
      final online = segment.value == 1;
      if (online && _onlineHolder.isEmpty) _onlineHolder.add(OnlineOrdersView());
      return Column(children: [
        Expanded(child: IndexedStack(index: online ? 1 : 0, children: [_sales, _onlineHolder.isEmpty ? const SizedBox.shrink() : _onlineHolder.first])),
        Material(
          color: p.surface,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.s4, vertical: Space.s1),
              child: SegmentedButton<int>(
                key: const Key('ordersSegment'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: 0, label: Text('Sales'.tr), icon: Icon(Icons.receipt_long_outlined)),
                  ButtonSegment(value: 1, label: Text(s.newCount.value > 0 ? 'Online orders (@a0)'.trParams({'a0': '${s.newCount.value}'}) : 'Online orders'.tr), icon: const Icon(Icons.storefront_outlined)),
                ],
                selected: {segment.value},
                onSelectionChanged: (v) => segment.value = v.first,
              ),
            ),
          ),
        ),
      ]);
    });
  }
}
