import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/app/data/services/network_status_service.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

enum SyncTone { calm, working, local, attention }

/// What the status pill says, as a pure function of the facts (so it is tested without a widget). L1: a small, calm indicator —
/// "All synced" (briefly, right after the last waiting sale went through) / "12 waiting" / "Offline – selling locally" — never a full-width
/// alarm; a sale the server REFUSED is the only thing that turns it to "attention" (the Needs-attention flow).
({String text, SyncTone tone, bool visible}) syncChipState({
  required bool interfaceOnline,
  required bool serverReachable,
  required int pending,
  required int failed,
  required bool syncing,
  required bool justSynced,
}) {
  String sales(int n) => '$n sale${n == 1 ? '' : 's'}';
  if (failed > 0) return (text: '${sales(failed)} rejected — tap to review${pending > 0 ? ' · $pending waiting' : ''}', tone: SyncTone.attention, visible: true);
  final local = !interfaceOnline || !serverReachable;
  if (local) return (text: pending > 0 ? 'Offline – selling locally · $pending waiting' : 'Offline – selling locally', tone: SyncTone.local, visible: true);
  if (pending > 0) return (text: syncing ? 'Syncing $pending…' : '$pending waiting', tone: SyncTone.working, visible: true);
  if (justSynced) return (text: 'All synced', tone: SyncTone.calm, visible: true);
  return (text: '', tone: SyncTone.calm, visible: false);
}

/// Space the screen headers keep free under the status bar so the pill (an overlay) never sits on a title (FIX-10).
const double kStatusPillClearance = Space.s3;

/// Slim, app-wide status pill — wired into `MyApp`'s `builder:` in main.dart so every screen gets it with one change. A Stack overlay (not a
/// Column) so it never resizes or repositions `child`. Selling never depends on what it says.
class NetworkStatusBanner extends StatelessWidget {
  final Widget child;
  const NetworkStatusBanner({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<NetworkStatusService>()) return child;
    final status = Get.find<NetworkStatusService>();
    final syncService = Get.isRegistered<PendingSaleSyncService>() ? Get.find<PendingSaleSyncService>() : null;
    final reach = Get.isRegistered<ReachabilityService>() ? Get.find<ReachabilityService>() : null;
    return Stack(children: [
      child,
      Obx(() {
        final s = syncChipState(
          interfaceOnline: status.isOnline.value,
          serverReachable: reach?.isUp ?? true,
          pending: syncService?.pendingCount.value ?? 0,
          failed: syncService?.failedCount.value ?? 0,
          syncing: syncService?.isSyncing.value ?? false,
          justSynced: syncService?.justSynced.value ?? false,
        );
        if (!s.visible) return const SizedBox.shrink();
        final p = context.palette;
        final (bg, fg) = switch (s.tone) {
          SyncTone.attention => (p.dangerSoft, p.dangerFg),
          SyncTone.local => (p.warningSoft, p.warningFg),
          SyncTone.working => (p.infoSoft, p.infoFg),
          SyncTone.calm => (p.successSoft, p.successFg),
        };
        final tappable = s.tone == SyncTone.attention && (AppPreferences.cachedToken ?? '').isNotEmpty;
        return Positioned(
          top: 0, left: 0, right: 0,
          child: SafeArea(
            bottom: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: GestureDetector(
                onTap: tappable && Get.currentRoute != Routes.posNeedsAttention ? () => Get.toNamed(Routes.posNeedsAttention) : null,
                child: Semantics(
                  liveRegion: true,
                  child: Container(
                    key: const Key('syncStatusPill'),
                    margin: EdgeInsets.zero, // FIX-10: hugs the status bar; screen headers keep kStatusPillClearance below it
                    padding: const EdgeInsets.symmetric(vertical: 1, horizontal: Space.s3),
                    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999), border: Border.all(color: fg.withValues(alpha: 0.25))),
                    child: Text(s.text, style: context.type.caption.copyWith(fontWeight: FontWeight.w600, color: fg)),
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    ]);
  }
}
