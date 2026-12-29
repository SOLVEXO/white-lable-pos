import 'package:solvexo_pos/app/modules/pos/widgets/pos_lock_button.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/modules/pos/utils/pos_access.dart';
import 'package:solvexo_pos/app/modules/pos/views/pos_hub_widgets.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';

/// The Stock tab (was "Products"): the two existing stock screens plus stock activity, grouped. Counts, transfers and
/// counts, transfers and batches are managers / owners only.
class PosStockHubView extends StatelessWidget {
  const PosStockHubView({super.key, this.access});

  /// Test seam; the app resolves it from the signed-in employee.
  final PosAccess? access;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PosAccess>(
      future: access != null ? Future.value(access) : PosAccess.current(),
      builder: (context, snap) {
        final a = snap.data ?? PosAccess.cashier;
        return HubScaffold(
          title: 'Stock'.tr,
          listKey: const Key('stockHub'),
          trailing: const PosLockButton(),
          children: [
            HubSection('Catalogue', [
              HubRow(icon: Icons.inventory_2_outlined, title: 'Products'.tr, subtitle: 'Search the catalogue and see prices'.tr, onTap: () => Get.toNamed(Routes.posProducts)),
            ]),
            HubSection('Stock', [
              HubRow(icon: Icons.fact_check_outlined, title: 'Stock on hand'.tr, subtitle: a.canManage ? 'Levels, low stock and adjustments'.tr : 'Levels and low stock'.tr, onTap: () => Get.toNamed(Routes.posInventory)),
              // G3.4: a cashier receives stock against approved purchase orders (no costs); managers get the whole supply area
              HubRow(
                icon: Icons.move_to_inbox_outlined,
                title: a.canManage ? 'Suppliers & receiving'.tr : 'Receive stock'.tr,
                subtitle: a.canManage ? 'Purchase orders, receiving and payables'.tr : 'Receive goods against an approved purchase order'.tr,
                onTap: () => Get.toNamed(a.canManage ? Routes.posSupply : Routes.posSupplyOrders),
              ),
              if (a.canManage) HubRow(icon: Icons.history_rounded, title: 'Stock activity'.tr, subtitle: 'Every change to stock, with who and why'.tr, onTap: () => Get.toNamed(Routes.posStockActivity), locked: true),
            ]),
            // G6.3: these were "Soon" placeholders; the screens exist since G3.1 / G3.2 / G4.6
            if (a.canManage)
              HubSection('Counts & movements', [
                HubRow(icon: Icons.checklist_rounded, title: 'Stock count'.tr, subtitle: 'Count by scan and review variances'.tr, onTap: () => Get.toNamed(Routes.posStockCount)),
                HubRow(icon: Icons.swap_horiz_rounded, title: 'Transfers'.tr, subtitle: 'Move stock between locations'.tr, onTap: () => Get.toNamed(Routes.posTransfers)),
                HubRow(icon: Icons.event_busy_outlined, title: 'Batches & expiry'.tr, subtitle: 'Lots, expiry dates and write-offs'.tr, onTap: () => Get.toNamed(Routes.posExpiry)),
              ]),
          ],
        );
      },
    );
  }
}
