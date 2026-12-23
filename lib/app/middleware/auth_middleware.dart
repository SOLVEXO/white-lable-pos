import 'package:solvexo_pos/app/data/services/pos_entitlement_service.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:get/get.dart';

/// Guards the POS terminal screens. Every POS backend endpoint requires the
/// store owner's own `seller` JWT — there is no separate "pos" account role,
/// so this checks for `role == 'seller'` (the locally-cached role; every sign-in in this app is a seller sign-in).
///
/// [requireActiveSession] additionally requires a PIN-logged-in employee with
/// an open register session (tracked locally via [AppPreferences] POS keys).
/// Use this on the POS terminal shell and its tabs; leave it false for the
/// PIN-login and open-register screens themselves, which establish that
/// session in the first place.
///
/// [allowWhenRestricted] marks the screens that stay reachable in *restricted mode* (the store has no
/// active POS plan and the backend is enforcing it — see [PosEntitlementService]): the shell, Orders /
/// sale detail (refund + void), reports, shift history and Settings (close shift, sign out). There, a
/// PIN-logged-in cashier with no open session is let through instead of being bounced to PIN login,
/// because there is nothing to open and nothing to sell.
class PosAccessMiddleware extends GetMiddleware {
  final bool requireActiveSession;
  final bool allowWhenRestricted;

  PosAccessMiddleware({
    this.requireActiveSession = false,
    this.allowWhenRestricted = false,
  });

  @override
  int? get priority => 1;

  /// Where a request for a guarded POS screen must go instead, or null to let it through. Pure, so it is tested without navigation.
  static String? redirectFor({
    required String? token,
    required String? role,
    required bool pinUnlocked,
    required bool hasPosSession,
    required bool requireActiveSession,
    required bool restricted,
    required bool allowWhenRestricted,
  }) {
    if (token == null || token.isEmpty) return Routes.posLogin;
    if (role != 'seller') return Routes.posLogin;
    // A device token alone never opens the till: after a cold start someone must sign in with a PIN first (a register session that
    // may still be open from before does not count).
    if (requireActiveSession && !pinUnlocked) return Routes.posPinLogin;
    if (requireActiveSession &&
        !hasPosSession &&
        !(allowWhenRestricted && restricted)) {
      return Routes.posPinLogin;
    }
    return null;
  }

  @override
  GetPage? onPageCalled(GetPage? page) {
    // Synchronous — checked against AppPreferences' in-memory cache (warmed at boot in main.dart), so a redirect happens before this
    // page is ever returned/rendered instead of one frame after (see AppPreferences.warmCache doc comment).
    final to = redirectFor(
      token: AppPreferences.cachedToken,
      role: AppPreferences.cachedRole,
      pinUnlocked: AppPreferences.cachedPinUnlocked,
      hasPosSession: AppPreferences.cachedHasPosSession,
      requireActiveSession: requireActiveSession,
      restricted: PosEntitlementService.isRestricted,
      allowWhenRestricted: allowWhenRestricted,
    );
    if (to == null) return page;
    if (to == Routes.posLogin && (AppPreferences.cachedToken ?? '').isEmpty) {
      AppPreferences.clearTokens();
    }
    Get.offAllNamed(to);
    return page;
  }
}
