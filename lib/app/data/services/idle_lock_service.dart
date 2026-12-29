import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/network_status_service.dart';
import 'package:solvexo_pos/app/data/services/offline_approval_service.dart';
import 'package:solvexo_pos/app/data/services/owner_session.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

enum UnlockResult { ok, wrongPin, differentEmployee, failed }

/// Locks the till to a PIN screen after the owner-set idle time (default 5 min).
///
/// Locking only COVERS the app (an overlay — see PosLockOverlay): every controller, the cart and the offline queue stay
/// exactly as they were, so nothing is lost and a sync in progress carries on. Unlocking re-runs PIN login for the SAME
/// employee; the new session token replaces the old one and the old one is revoked server-side. The owner's elevated
/// session ends the moment the till locks.
class IdleLockService extends GetxController with WidgetsBindingObserver {
  IdleLockService({
    PosRepository? posRepository,
    DateTime Function()? clock,
    bool Function()? employeeSignedIn,
    Duration checkEvery = const Duration(seconds: 10),
    Future<void> Function()? goToPinLogin,
  })  : _repo = posRepository,
        _goToPinLogin = goToPinLogin ?? (() async { await Get.offAllNamed(Routes.posPinLogin); }),
        _clock = clock ?? DateTime.now,
        _employeeSignedIn = employeeSignedIn ?? (() => AppPreferences.cachedHasPosSession),
        _checkEvery = checkEvery;

  PosRepository? _repo;
  PosRepository get _posRepo => _repo ??= PosRepository();
  final DateTime Function() _clock;
  final bool Function() _employeeSignedIn;
  final Duration _checkEvery;
  final Future<void> Function() _goToPinLogin;

  final RxBool locked = false.obs;
  final RxInt minutes = 5.obs;

  /// G4.4: the owner's "lock when the app goes to the background" (store security setting, cached on the device)
  final RxBool lockOnBackground = false.obs;
  final RxnString employeeName = RxnString();

  DateTime _lastActivity = DateTime.now();
  Timer? _timer;

  @override
  void onInit() {
    super.onInit();
    _lastActivity = _clock();
    unawaited(_loadMinutes());
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(_checkEvery, (_) => checkIdle());
    // FIX-10: the connection is back after an OFFLINE sign-in: ask for the PIN once more so the session becomes a real, online one
    if (Get.isRegistered<NetworkStatusService>()) _netWorker = ever<bool>(Get.find<NetworkStatusService>().isOnline, (on) => unawaited(upgradeOfflineSession(online: on)));
  }

  Worker? _netWorker;
  bool _upgradePrompted = false;

  /// Locks (cart and queue kept) when the signed-in session came from an offline PIN and the network is back; once per offline spell.
  Future<void> upgradeOfflineSession({required bool online}) async {
    if (!online || _upgradePrompted || locked.value || !_employeeSignedIn()) return;
    final t = await AppPreferences.getPosEmployeeToken();
    if (t == null || !t.startsWith('offlogin.')) return;
    _upgradePrompted = true;
    await lock();
  }

  @override
  void onClose() {
    _netWorker?.dispose();
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.onClose();
  }

  Future<void> _loadMinutes() async {
    minutes.value = await AppPreferences.getPosAutoLockMinutes();
    lockOnBackground.value = await AppPreferences.getPosLockOnBackground();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) onBackground();
  }

  /// The app left the screen: locks at once when the owner asked for it and someone is signed in. Public so a test can drive it.
  void onBackground() {
    if (lockOnBackground.value && _employeeSignedIn()) unawaited(lock());
  }

  /// The owner-set value, as last told by the backend (cached so it applies offline too).
  Future<void> setMinutes(int m) async {
    minutes.value = m < 1 ? 1 : m;
    await AppPreferences.setPosAutoLockMinutes(minutes.value);
  }

  /// Any touch on the screen.
  void onActivity() {
    if (!locked.value) _lastActivity = _clock();
  }

  /// Locks when someone is signed in and the idle time has elapsed. Public so a test (or a resume hook) can drive it.
  void checkIdle() {
    if (locked.value || !_employeeSignedIn()) return;
    if (_clock().difference(_lastActivity) >= Duration(minutes: minutes.value)) lock();
  }

  Future<void> lock() async {
    if (locked.value) return;
    OwnerSession.end(); // elevated access never survives a lock
    locked.value = true; // cover the screen first — there must be no window while anything is awaited
    employeeName.value = await AppPreferences.getPosEmployeeName();
  }

  /// Back in with the PIN of the employee who was signed in. A different employee's PIN does not unlock — "Switch user"
  /// is a proper PIN logout/login so attribution of the cart stays with whoever rang it.
  Future<UnlockResult> unlock(String pin) async {
    final storeId = await AppPreferences.getStoreId() ?? '';
    final email = await AppPreferences.getPosEmployeeEmail();
    final lockedId = await AppPreferences.getPosEmployeeId();
    if (storeId.isEmpty || email == null || email.isEmpty) return UnlockResult.failed;
    final res = await _posRepo.pinLogin(storeId: storeId, email: email, pin: pin);
    // FIX-10: no internet while the till was locked: the sealed verifier of THIS employee (they signed in here online before) opens it again
    if (!res.success && _posRepo.lastPinLoginUnreachable) {
      final off = await OfflineApprovalService.shared.login(storeId: storeId, email: email, pin: pin);
      if (!off.ok) return off.kind == 'wrong' ? UnlockResult.wrongPin : UnlockResult.failed;
      if (off.employeeId != lockedId) return UnlockResult.differentEmployee;
      final old = await AppPreferences.getPosEmployeeToken();
      await AppPreferences.setPosEmployeeToken(off.token!);
      if (old != null && !old.startsWith('offlogin.')) unawaited(_posRepo.pinLogoutWith(storeId, old)); // best effort; it is revoked when the network is back
      _lastActivity = _clock();
      locked.value = false;
      return UnlockResult.ok;
    }
    if (!res.success || res.employee == null) {
      // (the server counts the wrong guess toward the per-employee lock and the per-device limiter)
      return res.message != null && res.message!.toLowerCase().contains('invalid') ? UnlockResult.wrongPin : UnlockResult.failed;
    }
    if (res.employee!.id != lockedId) return UnlockResult.differentEmployee;
    final old = await AppPreferences.getPosEmployeeToken();
    if (res.employeeToken != null) await AppPreferences.setPosEmployeeToken(res.employeeToken!);
    if (old != null) unawaited(_posRepo.pinLogoutWith(storeId, old)); // the pre-lock token is now dead server-side
    _upgradePrompted = false; // a real, online session again
    _lastActivity = _clock();
    locked.value = false;
    return UnlockResult.ok;
  }

  /// Someone else takes over: a proper PIN logout (their token dies server-side) and the PIN screen. The cart snapshot and the
  /// offline queue are untouched; each queued sale keeps the cashier who rang it.
  Future<void> switchUser() async {
    final storeId = await AppPreferences.getStoreId() ?? '';
    if (storeId.isNotEmpty) await _posRepo.pinLogout(storeId);
    await AppPreferences.clearPosEmployee();
    releaseWithoutPin();
    await _goToPinLogin();
  }

  /// The Lock button's long-press: end the owner's elevated session and go straight to the PIN login for a different person. No overlay
  /// in between (it would only ask for the same employee's PIN); the cart is parked exactly as in "Switch user".
  Future<void> lockAndSwitchUser() async {
    if (locked.value) return;
    OwnerSession.end();
    await switchUser();
  }

  /// Dismisses the overlay without a PIN — only for flows that already ended the employee's session (switch user / sign out).
  void releaseWithoutPin() {
    _lastActivity = _clock();
    locked.value = false;
  }
}
