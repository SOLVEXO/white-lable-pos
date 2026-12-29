import 'package:solvexo_pos/app/modules/pos/widgets/pos_lock_button.dart';
import 'package:solvexo_pos/app/components/store_brand_logo.dart';
import 'package:solvexo_pos/app/data/services/store_branding_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/modules/pos/controllers/pos_bottom_nav_controller.dart';
import 'package:solvexo_pos/app/modules/pos/widgets/pos_restricted_banner.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// The five blueprint tabs (shared by the shell and by pushed screens that keep the bar visible, e.g. Settings).
List<AppDestination> posNavDestinations({int unresolved = 0, int onlineNew = 0}) => [
  AppDestination(icon: Icons.home_outlined, selectedIcon: Icons.home_rounded, label: 'Home'.tr),
  AppDestination(icon: Icons.point_of_sale_outlined, selectedIcon: Icons.point_of_sale_rounded, label: 'Sell'.tr),
  AppDestination(icon: Icons.receipt_long_outlined, selectedIcon: Icons.receipt_long_rounded, label: 'Orders'.tr, badge: onlineNew),
  AppDestination(icon: Icons.inventory_2_outlined, selectedIcon: Icons.inventory_2_rounded, label: 'Stock'.tr),
  AppDestination(icon: Icons.menu_rounded, selectedIcon: Icons.menu_open_rounded, label: 'More'.tr, badge: unresolved),
];

/// The POS shell: bottom bar on phones, a collapsible rail on tablets (one [AppShell]). The blueprint's five tabs — Home, Sell,
/// Orders, Stock, More — driven by [PosBottomNavController]. The More tab carries a badge with the number of offline sales
/// that still need attention (the service already counts them).
class PosMainView extends StatelessWidget {
  PosMainView({super.key});

  final controller = Get.find<PosBottomNavController>();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final unresolved = Get.isRegistered<PendingSaleSyncService>() ? Get.find<PendingSaleSyncService>().unresolvedCount.value : 0;
      final onlineNew = Get.isRegistered<OnlineOrderSyncService>() && OnlineOrderSyncService.supported ? Get.find<OnlineOrderSyncService>().newCount.value : 0;
      return AppShell(
        destinations: posNavDestinations(unresolved: unresolved, onlineNew: onlineNew),
        currentIndex: controller.selectedIndex.value,
        onDestinationSelected: controller.changeTab,
        topBanner: const PosRestrictedBanner(),
        railHeader: (extended) => Row(
          children: [
            const StoreBrandLogo(size: 40),
            if (extended) ...[
              const SizedBox(width: Space.s3),
              Expanded(child: _BrandName(style: context.type.title.copyWith(color: context.palette.textPrimary))),
            ],
          ],
        ),
        railFooter: (extended) => extended ? const PosLockButton(extended: true) : const PosLockButton(),
        body: controller.screens[controller.selectedIndex.value],
      );
    });
  }
}

/// The store's name (as its website shows it); "Solvexo POS" before a store is known.
class _BrandName extends StatelessWidget {
  const _BrandName({required this.style});
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final b = StoreBrandingService.maybe;
    Widget text(String n) => Text(n.isEmpty ? 'Solvexo POS'.tr : n, maxLines: 1, overflow: TextOverflow.clip, style: style);
    return b == null ? text('') : Obx(() => text(b.storeId.value.isEmpty ? '' : b.storeName.value));
  }
}
