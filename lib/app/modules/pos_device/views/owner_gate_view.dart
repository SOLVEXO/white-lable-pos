import 'package:solvexo_pos/app/components/store_brand_logo.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/models/common_models/social_login_model.dart';
import 'package:solvexo_pos/app/data/repositories/auth_repository.dart';
import 'package:solvexo_pos/app/data/services/network_status_service.dart';
import 'package:solvexo_pos/app/data/services/owner_reauth.dart';
import 'package:solvexo_pos/app/data/services/owner_session.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/data/services/social_auth_service.dart';
import 'package:solvexo_pos/config/app_env.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// Owner re-authentication — the ONE prompt every owner-only screen and action goes through (the route middleware, [OwnerGate.ensure] and the
/// "I am the owner" button all land here). The owner proves it is them again, by the methods THEIR account has: the password, "Continue with Google"
/// (a fresh Google sign-in whose account must be the one that owns this store), or Apple (only when the Apple flag is on). Either way the server
/// answers with a short-lived, in-memory session ([OwnerSession]); nothing is stored on the device. A manager PIN never unlocks this.
class OwnerGateView extends StatefulWidget {
  const OwnerGateView({
    super.key,
    AuthRepository? authRepository,
    SocialAuthService? socialAuth,
    bool Function()? isOnline,
    bool? appleEnabled,
  }) : _auth = authRepository,
       _social = socialAuth,
       _isOnline = isOnline,
       _appleEnabled = appleEnabled;
  final AuthRepository? _auth;
  final SocialAuthService? _social;
  final bool Function()? _isOnline;
  final bool? _appleEnabled;

  @override
  State<OwnerGateView> createState() => _OwnerGateViewState();
}

class _OwnerGateViewState extends State<OwnerGateView> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;
  String _email = '';
  String? _challenge;

  List<String> _methods = const ['password'];
  bool _authoritative = false;
  bool _showPasswordAnyway = false;
  String? _providerBusy; // 'google' | 'apple' while that sign-in is running
  String? _providerError;
  bool _offline = false;

  bool get _appleOn =>
      widget._appleEnabled ??
      (AppEnv.appleSignInEnabled && SocialAuthService.appleSupported);
  bool get _hasPassword => _methods.contains('password');
  bool get _hasGoogle => _methods.contains('google');
  bool get _hasApple => _methods.contains('apple') && _appleOn;
  bool get _providerSupported => OwnerReauth.serverSupports();

  /// A provider-only owner on a server that cannot unlock with a provider yet: say so instead of offering a button that cannot work.
  bool get _olderServerBlocksOwner =>
      !_providerSupported && !_hasPassword && (_hasGoogle || _hasApple);

  bool get _passwordVisible =>
      _hasPassword || _showPasswordAnyway || (!_hasGoogle && !_hasApple);

  bool _online() {
    final f = widget._isOnline;
    if (f != null) {
      return f();
    }
    return !Get.isRegistered<NetworkStatusService>() ||
        Get.find<NetworkStatusService>().isOnline.value;
  }

  @override
  void initState() {
    super.initState();
    AppPreferences.getUserEmail().then((e) {
      if (mounted) setState(() => _email = e ?? '');
    });
    _loadMethods();
  }

  Future<void> _loadMethods() async {
    final r = await OwnerReauth.resolve();
    if (mounted) {
      setState(() {
        _methods = r.methods;
        _authoritative = r.authoritative;
      });
    }
    // Best effort: what the server says now (a till signed in before this existed has no list). What it supports comes from the capabilities probe the app already runs.
    List<String>? refreshed;
    try {
      refreshed = await (widget._auth ?? AuthRepository())
          .refreshOwnerReauthMethods();
    } catch (_) {
      refreshed = null; // the list from sign-in stands
    }
    if (!mounted) return;
    setState(() {
      if (refreshed != null && refreshed.isNotEmpty) {
        _methods = refreshed;
        _authoritative = true;
      }
    });
  }

  Future<void> _continueWithProvider(String provider) async {
    if (_busy || _providerBusy != null) return;
    if (!_online()) {
      setState(() => _offline = true);
      return;
    }
    setState(() {
      _providerBusy = provider;
      _providerError = null;
      _offline = false;
    });
    final social = widget._social ?? SocialAuthService();
    SocialLoginModel? credential;
    try {
      credential = provider == 'google'
          ? await social.signInWithGoogle()
          : await social.signInWithApple();
    } catch (e) {
      debugPrint('❌ Owner $provider sign-in error: ${e.runtimeType}');
      if (!mounted) return;
      setState(() {
        _providerBusy = null;
        _providerError =
            '${provider == 'google' ? 'Google' : 'Apple'} sign-in failed. Please try again.';
      });
      return;
    }
    if (!mounted) return;
    if (credential == null) {
      // cancelled: nothing to say, the prompt stays as it was
      setState(() => _providerBusy = null);
      return;
    }
    final reg = await AppPreferences.getDeviceRegistration();
    final storeId = reg.storeId ?? await AppPreferences.getStoreId() ?? '';
    final result = await (widget._auth ?? AuthRepository()).verifyOwnerProvider(
      credential: credential,
      storeId: storeId,
      deviceId: reg.deviceId,
    );
    if (!mounted) return;
    if (result.token != null) {
      _enter(result.token!);
      return;
    }
    if (result.challengeToken != null) {
      setState(() {
        _providerBusy = null;
        _challenge = result.challengeToken;
      });
      return;
    }
    final name = provider == 'google' ? 'Google' : 'Apple';
    setState(() {
      _providerBusy = null;
      switch (result.problem) {
        case OwnerReauthProblem.wrongAccount:
          _providerError = provider == 'google'
              ? OwnerReauth.wrongAccountMessage
              : OwnerReauth.wrongAppleAccountMessage;
        case OwnerReauthProblem.stale:
          _providerError =
              'That $name sign-in took too long. Please try again.';
        case OwnerReauthProblem.reused:
          _providerError =
              'That $name sign-in was already used. Please try again.';
        case OwnerReauthProblem.rateLimited:
          _providerError =
              'Too many attempts. Please wait a few minutes and try again.';
        case OwnerReauthProblem.network:
          _offline = true;
        case OwnerReauthProblem.olderServer:
          // remember what this server can do, so the prompt stops offering the button
          ServerCapabilities.features.remove(OwnerReauth.feature);
          if (ServerCapabilities.releaseTwo.value == null) {
            ServerCapabilities.releaseTwo.value = false;
          }
          _providerError = OwnerReauth.olderServerMessage;
        case OwnerReauthProblem.other || null:
          _providerError =
              '$name sign-in could not be confirmed. Please try again.';
      }
    });
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _password.text.isEmpty) return;
    if (!_online()) {
      setState(() => _offline = true);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _offline = false;
    });
    String? token;
    try {
      token = await (widget._auth ?? AuthRepository()).verifyOwnerPassword(
        email: _email,
        password: _password.text,
      );
    } on TwoFactorRequiredException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _challenge = e.challengeToken;
      });
      return;
    }
    if (!mounted) return;
    if (token == null) {
      setState(() {
        _busy = false;
        _error = 'That password did not work.';
      });
      return;
    }
    _enter(token);
  }

  /// The owner has two-factor on: the password passed, the code finishes it (nothing is persisted — same as the password path).
  Future<String?> _verifyCode(String code) async {
    final challenge = _challenge;
    if (challenge == null) {
      return 'Your sign-in step expired. Enter the password again.';
    }
    try {
      final token = await (widget._auth ?? AuthRepository())
          .completeOwnerTwoFactor(challengeToken: challenge, code: code);
      if (token == null) {
        return 'Could not verify the code. Please try again.';
      }
      _enter(token);
      return null;
    } on TwoFactorFailure catch (e) {
      if (e.challengeExpired) {
        if (mounted) setState(() => _challenge = null);
        return null;
      }
      return e.message;
    }
  }

  void _enter(String token) {
    OwnerSession.start(token);
    final next = (Get.arguments is Map)
        ? (Get.arguments as Map)['next'] as String?
        : null;
    if (next != null && next.isNotEmpty) {
      Get.offNamed(next);
    } else {
      Get.back(result: true);
    }
  }

  String _intro() {
    final ttl = OwnerSession.ttl.inMinutes;
    final tail =
        'Access ends after $ttl minutes of inactivity or when the till locks.';
    if (_olderServerBlocksOwner && !_showPasswordAnyway) {
      return 'Sign-in with Google is how $_email unlocks owner access. $tail';
    }
    if (_passwordVisible && !_hasGoogle && !_hasApple) {
      return 'Enter the password of $_email to continue. $tail';
    }
    if (_passwordVisible) {
      return 'Confirm it is you, $_email, to continue. $tail';
    }
    return 'Continue with the account that owns this store. $tail';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        title: Text('Owner access'.tr),
        leading: BackButton(onPressed: () => Get.back(result: false)),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(Space.s6),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight - Space.s12),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: _challenge != null
                      ? TwoFactorCodeForm(
                          subtitle:
                              'Enter the 6-digit code from your authenticator app to unlock owner access.'.tr,
                          cancelLabel: 'Back',
                          onVerify: _verifyCode,
                          onCancel: () => setState(() {
                            _challenge = null;
                            _password.clear();
                          }),
                        )
                      : AutofillGroup(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              GateHeader(
                                icon: Icons.admin_panel_settings_outlined,
                                leading: StoreBrandLogo(size: 64),
                                title: 'This area is for the store owner.'.tr,
                              ),
                              const SizedBox(height: Space.s3),
                              Text(
                                _intro(),
                                textAlign: TextAlign.center,
                                style: context.type.body.copyWith(
                                  color: p.textSecondary,
                                ),
                              ),
                              const SizedBox(height: Space.s6),
                              if (_offline) ...[
                                _Notice(
                                  key: const Key('ownerGateOffline'),
                                  icon: Icons.wifi_off_rounded,
                                  text: OwnerReauth.offlineMessage,
                                ),
                                const SizedBox(height: Space.s4),
                              ],
                              if (_olderServerBlocksOwner) ...[
                                _Notice(
                                  key: const Key('ownerGateOlderServer'),
                                  icon: Icons.system_update_alt_rounded,
                                  text: OwnerReauth.olderServerMessage,
                                ),
                                const SizedBox(height: Space.s4),
                                if (!_authoritative && !_showPasswordAnyway)
                                  TextButton(
                                    key: const Key('ownerGateIHavePassword'),
                                    onPressed: () => setState(
                                      () => _showPasswordAnyway = true,
                                    ),
                                    child: Text('I also have a password'.tr),
                                  ),
                              ] else ...[
                                if (_hasGoogle && _providerSupported) ...[
                                  GoogleSignInButton(
                                    key: const Key('ownerGateGoogle'),
                                    loading: _providerBusy == 'google',
                                    onPressed:
                                        _busy ||
                                            (_providerBusy != null &&
                                                _providerBusy != 'google')
                                        ? null
                                        : () => _continueWithProvider('google'),
                                  ),
                                  const SizedBox(height: Space.s3),
                                ],
                                if (_hasApple && _providerSupported) ...[
                                  AppleSignInButton(
                                    key: const Key('ownerGateApple'),
                                    label: 'Continue with Apple'.tr,
                                    loading: _providerBusy == 'apple',
                                    onPressed:
                                        _busy ||
                                            (_providerBusy != null &&
                                                _providerBusy != 'apple')
                                        ? null
                                        : () => _continueWithProvider('apple'),
                                  ),
                                  const SizedBox(height: Space.s3),
                                ],
                                if (_providerError != null) ...[
                                  Text(
                                    _providerError!,
                                    key: const Key('ownerGateProviderError'),
                                    textAlign: TextAlign.center,
                                    style: context.type.body.copyWith(
                                      color: p.danger,
                                    ),
                                  ),
                                  const SizedBox(height: Space.s3),
                                ],
                                if (_passwordVisible &&
                                    (_hasGoogle || _hasApple) &&
                                    _providerSupported) ...[
                                  Text(
                                    'or'.tr,
                                    textAlign: TextAlign.center,
                                    style: context.type.body.copyWith(
                                      color: p.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: Space.s3),
                                ],
                              ],
                              if (_passwordVisible &&
                                  !(_olderServerBlocksOwner &&
                                      !_showPasswordAnyway)) ...[
                                AppTextField(
                                  key: const Key('ownerGatePassword'),
                                  label: 'Owner password'.tr,
                                  controller: _password,
                                  prefixIcon: Icons.lock_outline_rounded,
                                  obscureText: true,
                                  showObscureToggle: true,
                                  autofocus: !_hasGoogle && !_hasApple,
                                  textInputAction: TextInputAction.done,
                                  autofillHints: const [AutofillHints.password],
                                  errorText: _error,
                                  onSubmitted: (_) => _submit(),
                                ),
                                const SizedBox(height: Space.s5),
                                AppButton(
                                  key: const Key('ownerGateContinue'),
                                  label: 'Continue'.tr,
                                  size: AppButtonSize.lg,
                                  loading: _busy,
                                  onPressed: _submit,
                                ),
                              ],
                            ],
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A calm, inline explanation (offline, older server) — not an error toast, so the rest of the prompt stays usable.
class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: Radii.rMd,
        border: Border.all(color: p.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: p.textSecondary),
          const SizedBox(width: Space.s3),
          Expanded(
            child: Text(
              text,
              style: context.type.body.copyWith(color: p.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}
