import 'package:solvexo_pos/app/data/models/common_models/auth_response_model.dart';
import 'package:solvexo_pos/app/data/models/common_models/social_login_model.dart';
import 'package:solvexo_pos/app/network/api_constaints.dart';
import 'package:solvexo_pos/app/network/base_client.dart';
import 'package:solvexo_pos/app/network/dio_exception_handler.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

/// Two ways in, both ending at the same place (tokens + user saved via
/// [AppPreferences], role forced to 'seller' since this app is seller-only):
///
/// - [socialLogin] — Google Sign-In, same endpoint the buyer app uses. A
///   first-time sign-in creates the account server-side (that's "signup").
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

  Future<AuthResponseModel?> login({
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
        final auth = AuthResponseModel.fromJson(response.data);
        await _persistAuth(auth);
        return auth;
      }

      return null;
    } on TwoFactorRequiredException {
      rethrow;
    } on DioException catch (e) {
      DioExceptionHandler.handleDioException(e);
      return null;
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

  Future<AuthResponseModel?> socialLogin(SocialLoginModel dto) async {
    try {
      debugPrint('🔄 Social login: ${dto.authProvider} - ${dto.email}');

      final response = await _baseClient.post(
        ApiConstants.socialLogin,
        data: dto.toJson(),
      );

      final challenge = challengeFrom(response.data);
      if (challenge != null) throw TwoFactorRequiredException(challenge);

      if (response.data['success'] == true) {
        final auth = AuthResponseModel.fromJson(response.data);
        await _persistAuth(auth);
        if ((dto.image ?? '').isNotEmpty) {
          await AppPreferences.saveProfileImage(dto.image!);
        }

        debugPrint('✅ Social login successful');
        return auth;
      }

      return null;
    } catch (e) {
      debugPrint('❌ Social login error: $e');
      rethrow;
    }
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
  }
}
