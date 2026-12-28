import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_session_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/offline_approval_service.dart';
import 'package:solvexo_pos/app/data/services/pos_entitlement_service.dart';
import 'package:solvexo_pos/app/data/repositories/seller_repository.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class PosPinLoginController extends GetxController {
  PosPinLoginController({PosRepository? posRepository, SellerRepository? sellerRepository})
      : _posRepo = posRepository ?? PosRepository(),
        _sellerRepo = sellerRepository ?? SellerRepository();

  final PosRepository _posRepo;
  final SellerRepository _sellerRepo;

  // ── State ─────────────────────────────────────────────────────────────────────
  final RxBool isLoading = false.obs;
  final RxBool isLoadingStore = false.obs;
  final RxString pin = ''.obs;
  final RxString email = ''.obs;
  final TextEditingController emailController = TextEditingController();

  // Store & register selection
  final RxList<Map<String, String>> registers = <Map<String, String>>[].obs;
  final Rx<Map<String, String>?> selectedRegister = Rx<Map<String, String>?>(null);
  final RxString storeId = ''.obs;

  static const int _pinLength = 4;

  @override
  void onInit() {
    super.onInit();
    _loadStore();
  }

  @override
  void onClose() {
    emailController.dispose();
    super.onClose();
  }

  // ── Load store registers from StoreModel (embedded registers[]) ───────────────
  Future<void> _loadStore() async {
    isLoadingStore.value = true;
    try {
      final sid = await AppPreferences.getStoreId();
      if (sid == null || sid.isEmpty) {
        CustomAppSnackbar.error('No active store. Please select a store first.'.tr);
        return;
      }
      storeId.value = sid;
      // A registered device is bound to ONE register (the backend refuses to open a session on any other), and its token
      // can't read the store document — so there is nothing to choose.
      if (AppPreferences.cachedDeviceMode) {
        final reg = await AppPreferences.getDeviceRegistration();
        if (reg.registerId != null) {
          registers.assignAll([{'id': reg.registerId!, 'name': reg.name ?? 'This register'}]);
          selectedRegister.value = registers.first;
        }
        return;
      }
      final store = await _sellerRepo.getStoreById(sid);
      if (store != null && store.registers.isNotEmpty) {
        registers.assignAll(
          store.registers
              .map((r) => {'id': r.id, 'name': r.name})
              .toList(),
        );
        selectedRegister.value = registers.first;
      }
    } catch (e) {
      debugPrint('❌ _loadStore: $e');
    } finally {
      isLoadingStore.value = false;
    }
  }

  // ── PIN keypad ────────────────────────────────────────────────────────────────
  void appendDigit(String digit) {
    if (pin.value.length >= _pinLength) return;
    pin.value += digit;
    if (pin.value.length == _pinLength) _submit();
  }

  void backspace() {
    if (pin.value.isNotEmpty) {
      pin.value = pin.value.substring(0, pin.value.length - 1);
    }
  }

  void clearPin() => pin.value = '';

  // ── Submit ────────────────────────────────────────────────────────────────────
  Future<void> _submit() async {
    final emailVal = emailController.text.trim();
    if (emailVal.isEmpty) {
      CustomAppSnackbar.warning('Enter your employee email first.'.tr);
      clearPin();
      return;
    }
    if (selectedRegister.value == null) {
      CustomAppSnackbar.warning('Select a register to continue.'.tr);
      clearPin();
      return;
    }
    isLoading.value = true;
    try {
      final result = await _posRepo.pinLogin(
        storeId: storeId.value,
        email: emailVal,
        pin: pin.value,
      );

      if (!result.success || result.employee == null) {
        // FIX-10: no internet (not a refusal): an employee who signed in on THIS till while online can sign in with the sealed verifier
        if (_posRepo.lastPinLoginUnreachable && await _signInOffline(emailVal, pickedRegisterId: selectedRegister.value!['id']!)) return;
        if (!_posRepo.lastPinLoginUnreachable) CustomAppSnackbar.error(_friendlyError(result.message ?? ''));
        clearPin();
        return;
      }

      final employee = result.employee!;

      // Persist employee context
      await AppPreferences.savePosEmployee(
        id: employee.id,
        name: employee.name,
        role: employee.role,
      );
      await AppPreferences.setPosEmployeeEmail(emailVal);
      if (result.employeeToken != null) {
        await AppPreferences.setPosEmployeeToken(result.employeeToken!);
      }

      final activeSession = result.activeSession;
      final pickedRegisterId = selectedRegister.value!['id']!;

      // PIN login itself is never blocked by the plan. Ask the backend whether selling is allowed; if the
      // plan is inactive AND enforced, go to the restricted shell (close shift, reports, refund/void,
      // sign out) instead of Open Register — there is nothing to open and nothing to sell.
      final restricted = await (PosEntitlementService.maybe?.checkPlan(storeId: storeId.value) ?? Future.value(false));
      if (restricted) {
        if (activeSession != null && activeSession.isOpen) await _persistSession(activeSession);
        Get.offAllNamed(Routes.posHome);
        return;
      }

      if (activeSession != null && activeSession.isOpen) {
        if (activeSession.registerId != pickedRegisterId) {
          // The backend's "active session" lookup for this employee isn't
          // register-scoped — don't silently resume onto a register the
          // cashier didn't pick. Name the register it's actually open on.
          final openRegisterName = registers
                  .firstWhereOrNull((r) => r['id'] == activeSession.registerId)?['name'] ??
              'another register';
          CustomAppSnackbar.warning(
            'You already have an open session on "@a0". Switch to that register to resume, or ask a manager to close it first.'.trParams({'a0': openRegisterName}),
          );
          clearPin();
          return;
        }
        // Session already open on the register the cashier picked → skip
        // Open Register, go straight to POS.
        await _persistSession(activeSession);
        Get.offAllNamed(Routes.posHome);
      } else {
        // No active session for this employee — double-check the *picked*
        // register itself isn't already open (e.g. another employee opened
        // it moments ago), since pinLogin's activeSession isn't
        // register-scoped and could miss that race.
        final registerSession = await _posRepo.getActiveSession(
          storeId: storeId.value,
          registerId: pickedRegisterId,
        );
        if (registerSession != null && registerSession.isOpen) {
          await _persistSession(registerSession);
          Get.offAllNamed(Routes.posHome);
          return;
        }
        Get.offNamed(
          Routes.posOpenRegister,
          arguments: {
            'employee': employee,
            'registerId': pickedRegisterId,
            'registerName': selectedRegister.value!['name']!,
            'storeId': storeId.value,
          },
        );
      }
    } catch (e) {
      CustomAppSnackbar.error('Login failed. Please try again.'.tr);
      clearPin();
    } finally {
      isLoading.value = false;
    }
  }

  /// FIX-10: PIN sign-in with no internet. True = handled (signed in, or told why not); the caller then stops.
  Future<bool> _signInOffline(String emailVal, {required String pickedRegisterId}) async {
    final r = await OfflineApprovalService.shared.login(storeId: storeId.value, email: emailVal, pin: pin.value);
    if (!r.ok) {
      CustomAppSnackbar.error(switch (r.kind) {
        'wrong' => '${'Wrong PIN.'.tr} ${'@a0 tries left'.trParams({'a0': '${r.attemptsLeft}'})}',
        'locked' => 'Too many wrong PINs. Try again in about @a0 min.'.trParams({'a0': '${r.lockedUntil!.difference(DateTime.now()).inMinutes + 1}'}),
        _ => 'No internet, and this employee has not signed in on this till while online yet. Connect once and sign in.'.tr,
      });
      clearPin();
      return true;
    }
    // Only the employee whose shift this is may carry on with it; opening a shift needs the server.
    final sameEmployee = await AppPreferences.getPosEmployeeId() == r.employeeId;
    final hasShift = await AppPreferences.hasPosSession() && await AppPreferences.getPosRegisterId() == pickedRegisterId;
    if (!sameEmployee || !hasShift) {
      CustomAppSnackbar.warning('No open shift of yours on this till. Connect to the internet to open one.'.tr);
      clearPin();
      return true;
    }
    await AppPreferences.savePosEmployee(id: r.employeeId!, name: r.name ?? '', role: r.role ?? 'cashier');
    await AppPreferences.setPosEmployeeEmail(emailVal);
    await AppPreferences.setPosEmployeeToken(r.token!);
    CustomAppSnackbar.warning('Signed in offline. Sales are checked by the server when they sync.'.tr);
    Get.offAllNamed(Routes.posHome);
    return true;
  }

  Future<void> _persistSession(PosSessionModel s) async {
    await AppPreferences.savePosSession(
      sessionId: s.id,
      registerId: s.registerId,
      shiftId: s.shiftId,
      registerName: selectedRegister.value?['name'],
    );
  }

  String _friendlyError(String raw) {
    if (raw.toLowerCase().contains('invalid') ||
        raw.toLowerCase().contains('pin')) {
      return 'Invalid PIN. Please try again.';
    }
    if (raw.toLowerCase().contains('401')) return 'Authentication failed.';
    return 'Login failed. Please try again.';
  }

  void selectRegister(Map<String, String> reg) => selectedRegister.value = reg;
}
