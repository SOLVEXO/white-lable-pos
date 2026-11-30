// G6.7 — real simulator screenshots of the owner unlock prompt (the REAL OwnerGateView; repositories are stubs so every message is the app's own
// wording): password only, Google only, both, an older backend, a wrong Google account, offline.
// Theme: --dart-define=SHOT_THEME=dark (default light). Run (see docs): flutter test integration_test/g67_screens_shots_test.dart -d <udid> --dart-define-from-file=config/env/dev.json
// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response, FormData, MultipartFile;
import 'package:integration_test/integration_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:solvexo_pos/app/data/models/common_models/social_login_model.dart';
import 'package:solvexo_pos/app/data/repositories/auth_repository.dart';
import 'package:solvexo_pos/app/data/services/owner_reauth.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/data/services/social_auth_service.dart';
import 'package:solvexo_pos/app/modules/pos_device/views/owner_gate_view.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

class _Auth extends Mock implements AuthRepository {}

class _Social extends Mock implements SocialAuthService {}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const dark = String.fromEnvironment('SHOT_THEME') == 'dark';

  Future<void> settle(WidgetTester t, [int ms = 1200]) async {
    for (var i = 0; i < ms ~/ 100; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('owner unlock prompt in each state', (t) async {
    registerFallbackValue(
      const SocialLoginModel(
        authProvider: 'google',
        socialId: 'x',
        userName: 'x',
      ),
    );
    await AppPreferences.clearPreference();
    await AppPreferences.saveUserData(
      userId: 'u1',
      name: 'Olive Owner',
      email: 'olive@example.com',
      role: 'seller',
    );
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features.assignAll({OwnerReauth.feature});

    Future<void> show(
      String name,
      List<String> methods, {
      bool online = true,
      Future<void> Function()? then,
    }) async {
      await AppPreferences.setOwnerReauthMethods(methods);
      final auth = _Auth();
      final social = _Social();
      when(
        () => auth.refreshOwnerReauthMethods(),
      ).thenAnswer((_) async => null);
      when(() => social.signInWithGoogle()).thenAnswer(
        (_) async => const SocialLoginModel(
          authProvider: 'google',
          socialId: 'g',
          userName: 'x',
          token: 't',
        ),
      );
      when(
        () => auth.verifyOwnerProvider(
          credential: any(named: 'credential'),
          storeId: any(named: 'storeId'),
          deviceId: any(named: 'deviceId'),
        ),
      ).thenAnswer(
        (_) async =>
            const OwnerReauthResult.failed(OwnerReauthProblem.wrongAccount),
      );
      await t.pumpWidget(const SizedBox.shrink());
      Get.reset();
      await t.pumpWidget(
        GetMaterialApp(
          key: UniqueKey(),
          theme: dark ? AppTheme.dark : AppTheme.light,
          home: OwnerGateView(
            authRepository: auth,
            socialAuth: social,
            isOnline: () => online,
          ),
        ),
      );
      await settle(t);
      if (then != null) {
        await then();
      }
      print('SHOT $name');
      await settle(t, 1500);
    }

    await show('unlock_password', ['password']);
    await show('unlock_google', ['google']);
    await show('unlock_both', ['password', 'google']);
    await show(
      'unlock_google_wrong_account',
      ['google'],
      then: () async {
        await t.tap(find.byKey(const Key('ownerGateGoogle')));
        await settle(t, 600);
      },
    );
    await show(
      'unlock_google_offline',
      ['google'],
      online: false,
      then: () async {
        await t.tap(find.byKey(const Key('ownerGateGoogle')));
        await settle(t, 600);
      },
    );
    ServerCapabilities.releaseTwo.value =
        false; // production today: the backend without release #2
    await show('unlock_older_backend', ['google']);
    ServerCapabilities.resetForTest();
    await AppPreferences.clearPreference();
  });
}
