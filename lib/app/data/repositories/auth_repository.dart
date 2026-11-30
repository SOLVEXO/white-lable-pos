import 'package:solvexo_pos/app/data/models/common_models/auth_response_model.dart';
import 'package:solvexo_pos/app/data/services/owner_reauth.dart';
import 'package:solvexo_pos/app/data/models/common_models/social_login_model.dart';
import 'package:solvexo_pos/app/network/api_constaints.dart';
import 'package:solvexo_pos/app/network/base_client.dart';
import 'package:solvexo_pos/app/network/dio_exception_handler.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/utils/toast_util.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

/// Two ways in, both ending at the same place (tokens + user saved via
/// [AppPreferences], role forced to 'seller' since this app is seller-only):
///
/// - [socialLogin] — Google (or Apple) sign-in, same endpoint the buyer app uses, but sent with the POS client header so
///   the server refuses to create an account (login-only: ACCOUNT_NOT_FOUND). An older server without that mode would
///   create one, so a response that says `isNewUser` is treated as "no account" and its session is never kept.
/// - [login] — email/password. The buyer app dropped its UI for this
///   (Google Sign-In only, Phase 10), but the backend endpoint is still
///   live — verified directly against staging, not assumed from a comment.
///
/// This app has no buyer-only profile-editing/account-deletion endpoints,
/// so only what POS actually calls is kept.
/// Thrown by [AuthRepository.login] / [AuthRepository.socialLogin] / [AuthRepository.verifyOwnerPassword] when the
/// password (or Google/Apple) step passed but the store owner has two-factor on: the server hands back a short-lived
/// challenge instead of a session. Finish it with [AuthRepository.completeTwoFactor] (or
/// [AuthRepository.completeOwnerTwoFactor] on a registered till).
class TwoFactorRequiredException implements Exception {
  const TwoFactorRequiredException(this.challengeToken);
  final String challengeToken;
  @override
  String toString() => 'TwoFactorRequiredException';
}

/// A wrong, replayed or locked-out code — or an expired challenge. [message] is the server's wording, safe to show;
/// [challengeExpired] means the code step can't be retried and the user must start again from the password.
class TwoFactorFailure implements Exception {
  const TwoFactorFailure(this.message, {this.challengeExpired = false});
  final String message;
  final bool challengeExpired;
  @override
  String toString() => 'TwoFactorFailure($message)';
}

/// Why a sign-in did not complete. [message] is plain, final user-facing wording; nothing here leads to a creation flow.
enum SignInProblem { accountNotFound, accountBlocked, wrongPassword, network, other }

class SignInFailure implements Exception {
  const SignInFailure(this.problem, this.message);
  final SignInProblem problem;
  final String message;

  static const noAccountMessage =
      'No Solvexo account found for this sign-in. This app is for existing Solvexo store owners: create your account and store on Solvexo first, then sign in here.';

  static const accountNotFound = SignInFailure(SignInProblem.accountNotFound, noAccountMessage);

  /// Maps a failed sign-in request. [password] = the email/password request (a 401 there means wrong credentials).
  factory SignInFailure.fromDio(DioException e, {required bool password}) {
    final res = e.response;
    if (res == null) {
      return const SignInFailure(SignInProblem.network, 'No internet connection. Check your network and try again.');
    }
    final data = res.data;
    final code = data is Map ? data['code']?.toString() : null;
    final raw = data is Map ? data['message'] : null;
    final msg = (raw is List ? raw.join(', ') : raw?.toString()) ?? '';
    if (code == 'ACCOUNT_NOT_FOUND') return accountNotFound;
    final lower = msg.toLowerCase();
    final blocked = lower.contains('suspend') || lower.contains('deactivat') || lower.contains('inactive') || lower.contains('has been deleted') || lower.contains('disabled');
    if (blocked && msg.isNotEmpty) return SignInFailure(SignInProblem.accountBlocked, msg);
    if (res.statusCode == 401 && password) return const SignInFailure(SignInProblem.wrongPassword, 'Wrong email or password. Check them and try again.');
    if (res.statusCode == 429) return const SignInFailure(SignInProblem.other, 'Too many attempts. Wait a minute and try again.');
    if ((res.statusCode ?? 0) >= 500) return const SignInFailure(SignInProblem.other, 'Solvexo is having a problem right now. Try again in a moment.');
    return const SignInFailure(SignInProblem.other, 'Could not sign in. Please try again.');
  }

  @override
  String toString() => 'SignInFailure($problem)';
}

class AuthRepository {
  final BaseClient _baseClient = BaseClient();

  /// The challenge token of a `twoFactorRequired` login response, or null for a normal session response.
  static String? challengeFrom(dynamic body) {
    if (body is! Map) return null;
    final data = body['data'];
    if (data is Map && data['twoFactorRequired'] == true) {
      final t = data['challengeToken'];
      if (t is String && t.isNotEmpty) return t;
    }
    return null;
  }

  /// Second sign-in step: the challenge plus a 6-digit authenticator code or a recovery code. Persists the session.
  /// Throws [TwoFactorFailure] on a wrong/expired code; null only on an unexpected response shape.
  Future<AuthResponseModel?> completeTwoFactor({
    required String challengeToken,
    required String code,
  }) async {
    final body = await _postTwoFactor(challengeToken, code);
    if (body['success'] != true) return null;
    final auth = AuthResponseModel.fromJson(body);
    await _persistAuth(auth);
    return auth;
  }

  /// Same step for owner re-authentication on a registered till: returns the JWT and persists nothing (see
  /// [verifyOwnerPassword]).
  Future<String?> completeOwnerTwoFactor({
    required String challengeToken,
    required String code,
  }) async {
    final body = await _postTwoFactor(challengeToken, code);
    if (body['success'] != true) return null;
    return AuthResponseModel.fromJson(body).token.accessToken;
  }

  Future<Map<String, dynamic>> _postTwoFactor(
    String challengeToken,
    String code,
  ) async {
    try {
      final response = await _baseClient.post(
        ApiConstants.sellerTwoFactorVerify,
        data: {'challengeToken': challengeToken, 'code': code.trim()},
        requiresAuth: false,
      );
      final d = response.data;
      return d is Map<String, dynamic> ? d : <String, dynamic>{};
    } on DioException catch (e) {
      final data = e.response?.data;
      final raw = data is Map ? data['message'] : null;
      final msg = raw is List ? raw.join(', ') : raw?.toString();
      if (e.response != null && msg != null && msg.isNotEmpty) {
        throw TwoFactorFailure(
          msg,
          challengeExpired: msg.toLowerCase().contains('expired'),
        );
      }
      DioExceptionHandler.handleDioException(e);
      throw const TwoFactorFailure(
        'Could not verify the code. Check your connection and try again.',
      );
    }
  }

  /// Email + password. Back-compat wrapper over [loginOrThrow]: shows the failure as a toast and returns null.
  Future<AuthResponseModel?> login({
    required String email,
    required String password,
  }) async {
    try {
      return await loginOrThrow(email: email, password: password);
    } on SignInFailure catch (f) {
      ToastUtil.showToast(f.message);
      return null;
    }
  }

  /// Email + password. Throws [TwoFactorRequiredException] (code step) or [SignInFailure]; null only on an unexpected body.
  Future<AuthResponseModel?> loginOrThrow({
    required String email,
    required String password,
  }) async {
    try {
      final response = await _baseClient.post(
        ApiConstants.login,
        data: {'email': email, 'password': password, 'role': 'seller'},
        requiresAuth: false,
      );

      final challenge = challengeFrom(response.data);
      if (challenge != null) {
        await AppPreferences.setSignInMethod('password');
        throw TwoFactorRequiredException(challenge);
      }

      if (response.data['success'] == true) {
        final auth = AuthResponseModel.fromJson(response.data);
        await AppPreferences.setSignInMethod('password');
        await _persistAuth(auth);
        return auth;
      }

      return null;
    } on TwoFactorRequiredException {
      rethrow;
    } on DioException catch (e) {
      throw SignInFailure.fromDio(e, password: true);
    } catch (e) {
      debugPrint('❌ Login error: $e');
      return null;
    }
  }

  /// Owner re-authentication on a registered device: checks the password with the normal login endpoint but does NOT
  /// persist anything — the returned JWT goes into the in-memory [OwnerSession] only, so the device token in secure storage
  /// is never replaced by the owner's session. Null when the credentials are wrong or the account is not this store's owner.
  Future<String?> verifyOwnerPassword({
    required String email,
    required String password,
  }) async {
    try {
      final response = await _baseClient.post(
        ApiConstants.login,
        data: {'email': email, 'password': password, 'role': 'seller'},
        requiresAuth: false,
      );
      final challenge = challengeFrom(response.data);
      if (challenge != null) throw TwoFactorRequiredException(challenge);
      if (response.data['success'] == true) {
        return AuthResponseModel.fromJson(response.data).token.accessToken;
      }
      return null;
    } on TwoFactorRequiredException {
      rethrow;
    } on DioException catch (e) {
      DioExceptionHandler.handleDioException(e);
      return null;
    } catch (e) {
      debugPrint('❌ verifyOwnerPassword: $e');
      return null;
    }
  }

  /// Google / Apple sign-in, login-only. Throws [TwoFactorRequiredException] or [SignInFailure]; never creates an account.
  Future<AuthResponseModel?> socialLogin(SocialLoginModel dto) async {
    try {
      debugPrint('🔄 Social login: ${dto.authProvider}');

      final response = await _baseClient.post(
        ApiConstants.socialLogin,
        data: dto.toJson(),
        requiresAuth: false,
      );

      final challenge = challengeFrom(response.data);
      if (challenge != null) {
        await AppPreferences.setSignInMethod(dto.authProvider);
        throw TwoFactorRequiredException(challenge);
      }

      if (response.data['success'] == true) {
        // A server that predates login-only mode creates the account on first sign-in and says so. This app never signs
        // such an identity in (nothing is saved), and the user is told to create their account on Solvexo.
        if (isNewAccountResponse(response.data)) {
          debugPrint('⚠️ Server created a new account for a social sign-in; refusing the session');
          throw SignInFailure.accountNotFound;
        }
        final auth = AuthResponseModel.fromJson(response.data);
        await AppPreferences.setSignInMethod(dto.authProvider);
        await _persistAuth(auth);
        if ((dto.image ?? '').isNotEmpty) {
          await AppPreferences.saveProfileImage(dto.image!);
        }

        debugPrint('✅ Social login successful');
        return auth;
      }

      return null;
    } on DioException catch (e) {
      throw SignInFailure.fromDio(e, password: false);
    }
  }

  /// True when a social-login response says the account was created by this very request (`data.isNewUser`).
  static bool isNewAccountResponse(dynamic body) {
    if (body is! Map) return false;
    final data = body['data'];
    return data is Map && data['isNewUser'] == true;
  }

  /// Re-verifies the current user's role against a fresh server call
  /// (`GET /api/auth/getprofile`, JWT-guarded) instead of trusting the
  /// locally-cached value indefinitely — see the Phase 4 plan's note on
  /// `AppPreferences.setUserRole`'s doc comment for what this narrows (not
  /// eliminates) about the app-level role-gate's client-trust weakness.
  /// Returns null on any failure (offline, expired token, etc.) — callers
  /// should keep whatever's already cached rather than treat this as fatal.
  Future<String?> getProfile() async {
    try {
      final response = await _baseClient.get(
        ApiConstants.getMe,
        requiresAuth: true,
      );
      if (response.data['success'] == true) {
        final data = response.data['data'] as Map<String, dynamic>?;
        return data?['role'] as String?;
      }
      return null;
    } catch (e) {
      debugPrint('❌ getProfile error: $e');
      return null;
    }
  }

  Future<void> logout() async {
    try {
      await _baseClient.post(ApiConstants.logout);
      await AppPreferences.clearAccessToken();
    } catch (e) {
      // Ignore API errors (401 is OK here)
      debugPrint('Logout API error (ignored): $e');
    } finally {
      await AppPreferences.clearPreference();
    }
  }

  /// Shared by [login] and [socialLogin] — this app is seller-only, so the
  /// role is always persisted as 'seller' locally regardless of what the
  /// server echoes back (the /login call above already sends role:
  /// 'seller' and gets it back verified; /social-login has no role
  /// parameter at all, so this is what makes that path consistent too).
  Future<void> _persistAuth(AuthResponseModel auth) async {
    await AppPreferences.setTokens(
      accessToken: auth.token.accessToken,
      refreshToken: auth.token.refreshToken,
    );
    await AppPreferences.saveUserData(
      userId: auth.user.id,
      name: auth.user.name,
      email: auth.user.email,
      role: 'seller',
    );
    await AppPreferences.setOwnerReauthMethods(auth.reauthMethods);
  }

  /// G6.7: owner unlock with a FRESH Google/Apple ID token instead of the password — the same endpoint the password goes to, answered with the same
  /// owner session (or the same two-factor challenge). Persists nothing; the JWT goes into the in-memory [OwnerSession] by the caller.
  /// Never throws for a server/network answer: the outcome says what happened ([OwnerReauthProblem]).
  Future<OwnerReauthResult> verifyOwnerProvider({
    required SocialLoginModel credential,
    required String storeId,
    String? deviceId,
  }) async {
    try {
      final response = await _baseClient.post(
        ApiConstants.login,
        data: {
          'authProvider': credential.authProvider,
          'token': credential.token,
          'ownerStoreId': storeId,
          'role': 'seller',
          if (deviceId != null && deviceId.isNotEmpty) 'deviceId': deviceId,
        },
        requiresAuth: false,
      );
      final challenge = challengeFrom(response.data);
      if (challenge != null) return OwnerReauthResult.challenge(challenge);
      if (response.data['success'] == true) {
        return OwnerReauthResult.session(AuthResponseModel.fromJson(response.data).token.accessToken);
      }
      return const OwnerReauthResult.failed(OwnerReauthProblem.other);
    } on DioException catch (e) {
      final offline = e.response == null;
      return OwnerReauthResult.failed(
        offline ? OwnerReauthProblem.network : OwnerReauth.classify(e.response?.statusCode, e.response?.data),
      );
    } catch (e) {
      debugPrint('❌ verifyOwnerProvider: ${e.runtimeType}');
      return const OwnerReauthResult.failed(OwnerReauthProblem.other);
    }
  }

  /// G6.7: asks the server (device token) how the owner of this till's store can unlock owner access. Null when it cannot say (offline, or a server
  /// that predates the field). Caches a definite answer.
  Future<List<String>?> refreshOwnerReauthMethods() async {
    try {
      final response = await _baseClient.get(ApiConstants.posDeviceMe, requiresAuth: true);
      final d = response.data is Map ? (response.data as Map)['data'] : null;
      final m = d is Map ? d['ownerReauthMethods'] : null;
      if (m is! List) return null;
      final list = [for (final x in m) '$x'];
      await AppPreferences.setOwnerReauthMethods(list);
      return list;
    } catch (_) {
      return null;
    }
  }
}
