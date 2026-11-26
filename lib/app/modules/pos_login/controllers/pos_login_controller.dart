import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';
import 'package:solvexo_pos/app/data/repositories/auth_repository.dart';
import 'package:solvexo_pos/app/data/models/common_models/social_login_model.dart';
import 'package:solvexo_pos/app/data/services/pos_device_service.dart';
import 'package:solvexo_pos/app/data/services/social_auth_service.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/config/app_env.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';

/// Entry point for the standalone POS app — LOGIN ONLY. The app is for people who already have a Solvexo account and store:
/// email/password and Google (plus Apple when `AppEnv.appleSignInEnabled`), always as role 'seller'. There is no sign-up, no
/// store creation and no seller onboarding here. Every way a sign-in can fail ends in one plain message on this screen
/// ([notice]); nothing leads to a creation flow.
///
/// A successful sign-in routes to [Routes.sellerStores], which signs an account with no store out again (see
/// [pendingNotice]).
class PosLoginController extends GetxController {
  /// A message to show on the next visit to this screen — set by whatever signed the user out (e.g. "no store yet").
  static String? pendingNotice;

  PosLoginController({
    AuthRepository? authRepository,
    SocialAuthService? socialAuth,
  }) : _authRepository = authRepository ?? AuthRepository(),
       _socialAuth = socialAuth ?? SocialAuthService();

  final AuthRepository _authRepository;
  final SocialAuthService _socialAuth;

  final emailController = TextEditingController();
  final passwordController = TextEditingController();

  final RxBool obscurePassword = true.obs;
  final RxBool isEmailLoading = false.obs;
  final RxBool isGoogleLoading = false.obs;
  final RxBool isAppleLoading = false.obs;
  // True while checking for an already-saved session on launch — the view
  // shows a bare loading state instead of the form during this, so a
  // returning seller never sees a flash of the login screen.
  final RxBool isCheckingSession = true.obs;

  /// Set once the password / Google / Apple step passed but the owner has two-factor on: the view then shows the code
  /// step instead of the form. Cleared by [cancelTwoFactor] or on success.
  final Rxn<String> twoFactorChallenge = Rxn<String>();

  /// The one message shown above the form after a failed (or refused) sign-in. Null = nothing to say.
  final Rxn<String> notice = Rxn<String>();

  bool get showApple => AppEnv.appleSignInEnabled;

  bool get isBusy =>
      isEmailLoading.value || isGoogleLoading.value || isAppleLoading.value;

  @override
  void onInit() {
    super.onInit();
    notice.value = pendingNotice;
    pendingNotice = null;
    _restoreSession();
  }

  /// The token IS saved correctly on every login (AuthRepository._persistAuth)
  /// — what was missing is this: `AppPages.initialRoute` always points at
  /// this screen regardless of whether a session already exists, so a
  /// returning seller looked "logged out" on every cold start even though
  /// nothing was ever lost. seller_stores/PosAccessMiddleware already
  /// self-heal if this token turns out to be expired (DioService's 401
  /// handling clears it and routes back here), so it's safe to just try.
  Future<void> _restoreSession() async {
    final token = await AppPreferences.getAccessTokenAsync();
    if (token != null && token.isNotEmpty) {
      Get.offAllNamed(
        AppPreferences.cachedDeviceMode
            ? Routes.posPinLogin
            : Routes.sellerStores,
      );
      return;
    }
    // The device lost its registration (revoked by the owner): say so, and that its unsynced sales are safe.
    if (Get.isRegistered<PosDeviceService>()) {
      final notice = Get.find<PosDeviceService>().revokedNotice.value;
      if (notice != null) CustomAppSnackbar.warning(notice);
    }
    isCheckingSession.value = false;
  }

  void toggleObscurePassword() =>
      obscurePassword.value = !obscurePassword.value;

  Future<void> loginWithEmail() async {
    if (isBusy) return;

    final email = emailController.text.trim();
    final password = passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      notice.value = 'Enter your email and password.';
      return;
    }

    notice.value = null;
    isEmailLoading.value = true;
    try {
      final auth = await _authRepository.loginOrThrow(
        email: email,
        password: password,
      );
      if (auth == null) {
        notice.value = 'Could not sign in. Please try again.';
        return;
      }
      Get.offAllNamed(Routes.sellerStores);
    } on TwoFactorRequiredException catch (e) {
      twoFactorChallenge.value = e.challengeToken;
    } on SignInFailure catch (f) {
      notice.value = f.message;
    } finally {
      isEmailLoading.value = false;
    }
  }

  Future<void> continueWithGoogle() async {
    if (isBusy) return;
    notice.value = null;
    isGoogleLoading.value = true;
    try {
      final dto = await _socialAuth.signInWithGoogle();
      if (dto == null) {
        // User cancelled — no error to show.
        return;
      }
      await _finishSocial(dto, 'Google');
    } catch (e) {
      debugPrint('❌ Google sign in error: ${e.runtimeType}');
      notice.value = 'Google sign in failed. Please try again.';
    } finally {
      isGoogleLoading.value = false;
    }
  }

  /// Sign in with Apple (iOS; only reachable when `AppEnv.appleSignInEnabled`). Login-only, like Google.
  Future<void> continueWithApple() async {
    if (isBusy) return;
    notice.value = null;
    isAppleLoading.value = true;
    try {
      final dto = await _socialAuth.signInWithApple();
      if (dto == null) return; // cancelled
      await _finishSocial(dto, 'Apple');
    } catch (e) {
      debugPrint('❌ Apple sign in error: ${e.runtimeType}');
      notice.value = 'Apple sign in failed. Please try again.';
    } finally {
      isAppleLoading.value = false;
    }
  }

  Future<void> _finishSocial(SocialLoginModel dto, String provider) async {
    try {
      final auth = await _authRepository.socialLogin(dto);
      if (auth == null) {
        notice.value = '$provider sign in failed. Please try again.';
        return;
      }
      Get.offAllNamed(Routes.sellerStores);
    } on TwoFactorRequiredException catch (e) {
      twoFactorChallenge.value = e.challengeToken;
    } on SignInFailure catch (f) {
      notice.value = f.message;
    }
  }

  /// Second step. Returns null on success (already routed on), else the message for the code field. An expired
  /// challenge (or one the server no longer accepts) sends the user back to the password step with a notice.
  Future<String?> verifyTwoFactor(String code) async {
    final challenge = twoFactorChallenge.value;
    if (challenge == null) {
      return 'Your sign-in step expired. Enter your email and password again.';
    }
    try {
      final auth = await _authRepository.completeTwoFactor(
        challengeToken: challenge,
        code: code,
      );
      if (auth == null) return 'Could not verify the code. Please try again.';
      twoFactorChallenge.value = null;
      passwordController.clear();
      Get.offAllNamed(Routes.sellerStores);
      return null;
    } on TwoFactorFailure catch (e) {
      if (e.challengeExpired) {
        cancelTwoFactor();
        CustomAppSnackbar.warning(e.message);
        return null;
      }
      return e.message;
    } catch (e) {
      debugPrint('❌ Two-factor verify error: ${e.runtimeType}');
      return 'Could not verify the code. Please try again.';
    }
  }

  void cancelTwoFactor() {
    twoFactorChallenge.value = null;
    passwordController.clear();
  }

  @override
  void onClose() {
    emailController.dispose();
    passwordController.dispose();
    super.onClose();
  }
}
