import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/idle_lock_service.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// Locks the till at once (no confirmation): a short haptic, then the PIN overlay. Cart, held sales, shift and offline queue stay as they are.
void lockTillNow() {
  if (!Get.isRegistered<IdleLockService>()) return;
  HapticFeedback.lightImpact();
  SemanticsService.announce('Till locked'.tr, Get.locale?.languageCode == 'ur' ? TextDirection.rtl : TextDirection.ltr);
  Get.find<IdleLockService>().lock();
}

/// "Lock & switch user": straight to the PIN login for a different person (the cart stays parked for the original cashier).
void lockAndSwitchUserNow() {
  if (!Get.isRegistered<IdleLockService>()) return;
  HapticFeedback.mediumImpact();
  Get.find<IdleLockService>().lockAndSwitchUser();
}

/// The 🔒 button on every main till screen: tap = lock now, long-press = lock & switch user.
class PosLockButton extends StatelessWidget {
  const PosLockButton({super.key, this.extended = false});

  /// A labelled version for the tablet rail.
  final bool extended;

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<IdleLockService>()) return const SizedBox.shrink();
    final p = context.palette;
    final tip = 'Lock till — hold to switch user'.tr;
    final icon = Icon(Icons.lock_outline_rounded, color: p.textSecondary);
    return Tooltip(
      message: tip,
      triggerMode: TooltipTriggerMode.manual, // a long-press means "switch user", not "show the tip"
      child: Semantics(
        button: true,
        label: tip,
        child: InkResponse(
          key: const Key('posLockButton'),
          radius: Space.minTouch / 2 + 4,
          onTap: lockTillNow,
          onLongPress: lockAndSwitchUserNow,
          child: extended
              ? ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: Space.minTouch),
                  child: Row(children: [
                    const SizedBox(width: Space.s3),
                    icon,
                    const SizedBox(width: Space.s3),
                    Expanded(child: Text('Lock till'.tr, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.label.copyWith(color: p.textPrimary))),
                  ]),
                )
              : SizedBox(width: Space.minTouch, height: Space.minTouch, child: Center(child: icon)),
        ),
      ),
    );
  }
}
