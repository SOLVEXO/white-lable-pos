import 'package:solvexo_pos/app/modules/pos/widgets/pos_lock_button.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/modules/pos_team/controllers/team_common.dart';
import 'package:solvexo_pos/app/modules/pos_team/views/staff_profile_view.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/modules/pos_team/controllers/clock_controller.dart';
import 'package:solvexo_pos/app/modules/pos/utils/pos_access.dart';
import 'package:solvexo_pos/app/modules/pos/views/pos_hub_widgets.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant_service.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';

/// The More tab: everything that is not selling, orders or stock, grouped, with the rows each role may open. Every row opens an
/// EXISTING screen behind its existing guard (owner gate / manager PIN / plan) — this tab only decides what is shown.
class PosMoreHubView extends StatelessWidget {
  const PosMoreHubView({super.key, this.access, this.unresolvedOverride});

  final PosAccess? access;
  final int? unresolvedOverride;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PosAccess>(
      future: access != null ? Future.value(access) : PosAccess.current(),
      builder: (context, snap) {
        final a = snap.data ?? PosAccess.cashier;
        // Obx only when there is something to observe (an Obx with no observable throws).
        if (unresolvedOverride == null && Get.isRegistered<PendingSaleSyncService>()) {
          final svc = Get.find<PendingSaleSyncService>();
          return Obx(() => _content(a, svc.unresolvedCount.value + _attendanceProblems(a)));
        }
        return _content(a, unresolvedOverride ?? 0);
      },
    );
  }

  /// G3.6: attendance problems a manager has to review count towards the Needs-attention badge (0 for a cashier, or when the app has no clock controller).
  int _attendanceProblems(PosAccess a) => a.canManage && Get.isRegistered<TeamClockController>() ? Get.find<TeamClockController>().anomalyCount.value : 0;

  /// More shows its destinations as equal-height tiles (a label that always fits), not a ragged list.
  Widget _g(String title, List<Widget> rows) => HubSection(title, rows, grid: true);

  Widget _content(PosAccess a, int unresolved) {
    return HubScaffold(
      title: 'More'.tr,
      listKey: const Key('moreHub'),
      trailing: const PosLockButton(),
      children: [
        _g('Till', [
          HubRow(key: const Key('hubLockTill'), icon: Icons.lock_outline_rounded, title: 'Lock till'.tr, subtitle: 'Locks now. The cart and offline sales stay'.tr, onTap: lockTillNow),
          HubRow(key: const Key('hubLockSwitch'), icon: Icons.swap_horiz_rounded, title: 'Lock & switch user'.tr, subtitle: 'Straight to the PIN login for someone else'.tr, onTap: lockAndSwitchUserNow),
        ]),
        _g('This shift', [
          HubRow(icon: Icons.schedule_rounded, title: 'Shift summary'.tr, subtitle: 'Sales, cash and card for the open shift'.tr, onTap: () => Get.toNamed(Routes.posSessionReport)),
          HubRow(icon: Icons.pause_circle_outline_rounded, title: 'Held sales'.tr, subtitle: 'Resume or discard parked sales'.tr, onTap: () => Get.toNamed(Routes.posHeldSales)),
          HubRow(icon: Icons.sync_problem_rounded, title: 'Sync & attention'.tr, subtitle: 'Offline sales that are not on the server yet'.tr, badge: unresolved, onTap: () => Get.toNamed(Routes.posNeedsAttention)),
          HubRow(icon: Icons.cloud_off_rounded, title: 'Offline mode'.tr, subtitle: 'What works without internet and what is waiting to sync'.tr, onTap: () => Get.toNamed(Routes.posOfflineMode)),
        ]),
        _g('People', [
          HubRow(icon: Icons.groups_2_outlined, title: 'Customers'.tr, subtitle: 'Search, add, store credit and points'.tr, onTap: () => Get.toNamed(Routes.posCustomerDirectory)),
        ]),
        // G3.6: the clock, attendance, the roster and the attendance report (a cashier sees their own: the server filters)
        _g('Team', [
          HubRow(icon: Icons.schedule_rounded, title: 'Clock in'.tr, subtitle: 'Clock in and out, breaks, your next shifts'.tr, onTap: () => Get.toNamed(Routes.posTeamClock)),
          HubRow(icon: Icons.fact_check_outlined, title: a.canManage ? 'Attendance'.tr : 'My attendance'.tr, subtitle: a.canManage ? 'Everyone\'s hours, corrections and problems'.tr : 'Your hours'.tr, onTap: () => Get.toNamed(Routes.posTeamAttendance)),
          HubRow(icon: Icons.calendar_month_outlined, title: 'Roster'.tr, subtitle: 'Who works when'.tr, onTap: () => Get.toNamed(Routes.posTeamRoster)),
          HubRow(icon: Icons.insights_outlined, title: a.canManage ? 'Attendance report'.tr : 'My hours report'.tr, subtitle: 'Hours, late arrivals, missing clock-outs'.tr, onTap: () => Get.toNamed(Routes.posTeamReport)),
          // G5.1: staff profiles (last login, sales) — managers see everyone, a cashier their own
          HubRow(key: const Key('hubTeamMembers'), icon: Icons.badge_outlined, title: a.canManage ? 'Team members'.tr : 'My profile'.tr, subtitle: a.canManage ? 'Last login, clocked in, sales per person'.tr : 'Your last login and sales'.tr, onTap: () async {
            if (a.canManage) {
              Get.to(() => const TeamMembersView());
            } else {
              final me = await teamEmployeeId();
              if (me != null) Get.to(() => StaffProfileView(employeeId: me));
            }
          }),
        ]),
        // G3.5: cash in / out, expenses and the daybook (a cashier gets their own expenses and shifts only: the server filters)
        _g('Insights', [
          if (a.canManage) HubRow(icon: Icons.monitor_heart_outlined, title: 'Business pulse'.tr, subtitle: 'Today so far vs the same day last week'.tr, onTap: () => Get.toNamed(Routes.posPulse)),
          if (a.canManage && ServerCapabilities.has('insights')) HubRow(icon: Icons.lightbulb_outline_rounded, title: 'Insights'.tr, subtitle: 'Best sellers, what to reorder, slow stock'.tr, onTap: () => Get.toNamed(Routes.posInsights)),
          if (a.canManage) HubRow(icon: Icons.insights_rounded, title: 'Reports'.tr, subtitle: 'Sales, profit, products, tax, payments, cashiers, hours'.tr, onTap: () => Get.toNamed(Routes.posReports)),
          if (!a.canManage) HubRow(icon: Icons.insights_rounded, title: 'My sales'.tr, subtitle: 'Your sales, returns and hours'.tr, onTap: () => Get.toNamed(Routes.posReport, arguments: {'kind': 'cashiers'})),
        ]),
        Obx(() => RestaurantService.shared.setup.value.enabled ? _g('Restaurant', [HubRow(icon: Icons.table_restaurant_outlined, title: 'Tables & kitchen'.tr, subtitle: 'Open bills, split, send to the kitchen'.tr, onTap: () => Get.toNamed(Routes.posTables))]) : const SizedBox.shrink()),
        _g('Cash', [
          HubRow(icon: Icons.account_balance_wallet_outlined, title: 'Cash & expenses'.tr, subtitle: a.canManage ? 'Cash in / out, expenses and the daybook'.tr : 'Cash in / out, your expenses and your shifts'.tr, onTap: () => Get.toNamed(Routes.posCash)),
        ]),
        if (!a.canManage)
          _g('Stock', [
            HubRow(icon: Icons.inventory_rounded, title: 'Stock'.tr, subtitle: 'Look up quantities and low stock'.tr, onTap: () => Get.toNamed(Routes.posStockOverview)),
          ]),
        if (a.canManage)
          _g('Business', [
            HubRow(icon: Icons.inventory_rounded, title: 'Inventory'.tr, subtitle: 'Stock levels, history, counts and limits'.tr, onTap: () => Get.toNamed(Routes.posStockOverview)),
            HubRow(icon: Icons.local_shipping_outlined, title: 'Suppliers & POs'.tr, subtitle: 'Orders, receiving, supplier returns and payables'.tr, onTap: () => Get.toNamed(Routes.posSupply)),
            HubRow(icon: Icons.history_rounded, title: 'Past buyers'.tr, subtitle: 'Who has ordered from the store, and what they spent'.tr, onTap: () => Get.toNamed(Routes.posCustomers), locked: true),
            HubRow(icon: Icons.bar_chart_rounded, title: 'Daily report'.tr, subtitle: 'Sales, tenders and top products'.tr, onTap: () => Get.toNamed(Routes.posDailyReport), locked: true),
            HubRow(icon: Icons.date_range_rounded, title: 'Range report'.tr, subtitle: 'Any period'.tr, onTap: () => Get.toNamed(Routes.posRangeReport), locked: true),
            HubRow(icon: Icons.inventory_2_outlined, title: 'Catalog'.tr, subtitle: 'Price, barcode, HS code, category, stock'.tr, onTap: () => Get.toNamed(Routes.posCatalog), locked: true),
            HubRow(icon: Icons.sell_outlined, title: 'Products & pricing'.tr, subtitle: 'New products, categories, modifiers, price books, CSV import'.tr, onTap: () => Get.toNamed(Routes.posCatalogAdmin)),
            HubRow(icon: Icons.history_toggle_off_rounded, title: 'Shift history'.tr, subtitle: 'Past shifts and cash differences'.tr, onTap: () => Get.toNamed(Routes.posSessionHistory), locked: true),
          ]),
        if (a.canManage)
          _g('Team & security', [
            HubRow(icon: Icons.manage_accounts_outlined, title: 'Team & registers'.tr, subtitle: 'Employees, PINs and registers'.tr, onTap: () => Get.toNamed(Routes.sellerPosManagement), locked: true),
            HubRow(icon: Icons.devices_other_rounded, title: 'Devices'.tr, subtitle: 'Registered tills'.tr, onTap: () => Get.toNamed(Routes.posDevices), locked: true),
            HubRow(icon: Icons.admin_panel_settings_outlined, title: 'Roles'.tr, subtitle: 'Who may do what, and who approves'.tr, onTap: () => Get.toNamed(Routes.posRoles)),
            HubRow(icon: Icons.shield_outlined, title: 'Audit log'.tr, subtitle: 'Who did what, and when'.tr, onTap: () => Get.toNamed(Routes.posAuditLog), locked: true),
            HubRow(icon: Icons.badge_outlined, title: 'Tax profile'.tr, subtitle: 'NTN, STRN, returns policy'.tr, onTap: () => Get.toNamed(Routes.posTaxProfile), locked: true),
            HubRow(icon: Icons.verified_user_outlined, title: 'Verification'.tr, subtitle: 'Needed for Raast QR payments'.tr, onTap: () => Get.toNamed(Routes.posKyb), locked: true),
            HubRow(icon: Icons.workspace_premium_outlined, title: 'Plan status'.tr, subtitle: 'Your POS plan'.tr, onTap: () => Get.toNamed(Routes.posPlanStatus), locked: true),
          ]),
        _g('App', [
          HubRow(icon: Icons.privacy_tip_outlined, title: 'Permissions'.tr, subtitle: 'Camera, Bluetooth printer, local network'.tr, onTap: () => Get.toNamed(Routes.posPermissions)),
          if (a.canManage) HubRow(icon: Icons.tune_rounded, title: 'Store settings'.tr, subtitle: 'Receipt, alerts, security, backup & sync'.tr, onTap: () => Get.toNamed(Routes.posSettingsHub)),
          HubRow(icon: Icons.settings_outlined, title: 'Settings'.tr, subtitle: a.canManage ? 'Receipt, printer, tax, auto-lock, shift close'.tr : 'Printer, sound, auto-lock'.tr, onTap: () => Get.toNamed(Routes.posSettings)),
        ]),
      ],
    );
  }
}
