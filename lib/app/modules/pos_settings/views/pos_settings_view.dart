import 'package:solvexo_pos/app/modules/pos_settings/controllers/pos_settings_controller.dart';
import 'package:solvexo_pos/app/modules/pos_settings/widgets/appearance_section.dart';
import 'package:solvexo_pos/app/modules/pos_settings/widgets/notifications_section.dart';
import 'package:solvexo_pos/app/data/services/push_service.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:solvexo_pos/app/modules/pos_settings/widgets/pos_close_shift_button.dart';
import 'package:solvexo_pos/app/modules/pos_settings/widgets/pos_settings_profile_card.dart';
import 'package:solvexo_pos/app/modules/pos_settings/widgets/pos_settings_section.dart';
import 'package:solvexo_pos/app/modules/pos_settings/widgets/pos_settings_shimmer.dart';
import 'package:solvexo_pos/app/modules/pos/widgets/pos_app_bar.dart';
import 'package:solvexo_pos/app/modules/pos/controllers/pos_bottom_nav_controller.dart';
import 'package:solvexo_pos/app/modules/pos/views/pos_main_view.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class PosSettingsView extends StatelessWidget {
  PosSettingsView({super.key});

  final PosSettingsController controller = Get.put(PosSettingsController());

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final body = Column(
        children: [
          PosAppBar(title: 'Settings'.tr),
          Divider(height: 1, color: p.border),
          Expanded(
            child: Obx(() {
              if (controller.isLoading.value) {
                return const PosSettingsShimmer();
              }
              return RefreshIndicator(
                onRefresh: controller.refreshData,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(Space.s4, Space.s4, Space.s4, Space.s4 + MediaQuery.paddingOf(context).bottom),
                      children: [
                        PosSettingsProfileCard(controller: controller),
                        const SizedBox(height: Space.s6),
                        const AppearanceSection(), // G6.4: every role, this device only
                        const LanguageSection(), // L10
                        const PriceFreshnessSection(), // L1.1: when the sale screen's price age turns amber
                        if (PushService.supported) NotificationsSection(canManage: controller.isManager, appProjectId: Firebase.app().options.projectId),
                        ...controller.sections.map((s) => PosSettingsSectionWidget(section: s)),
                        const SizedBox(height: Space.s2),
                        PosCloseShiftButton(onTap: controller.showCloseShiftDialog),
                        const SizedBox(height: Space.s2),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ],
      );
    // The bottom bar stays visible (More is the tab Settings belongs to); tapping a tab goes there. Without the shell (tests) it is a plain page.
    if (!Get.isRegistered<PosBottomNavController>()) return Scaffold(backgroundColor: p.background, body: body);
    final nav = Get.find<PosBottomNavController>();
    return AppShell(
      destinations: posNavDestinations(),
      currentIndex: PosBottomNavController.moreTab,
      onDestinationSelected: (i) {
        nav.changeTab(i);
        Get.until((r) => r.isFirst);
      },
      body: body,
    );
  }
}
