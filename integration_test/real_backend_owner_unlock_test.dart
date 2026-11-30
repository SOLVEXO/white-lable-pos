// G6.7 — REAL end-to-end: owner unlock on a registered till against the real local backend.
//  • the real login tells the app how the owner can unlock (password); the till's own device token can ask again;
//  • the capabilities probe lists owner-reauth-google; the unlock prompt shows the password (no Google: this owner has none);
//  • the PASSWORD path still unlocks (wrong password refused, right one starts the owner session);
//  • a bogus provider token is refused with the server's own code (so the app can tell it from an older backend).
// (A real Google/Apple ID token cannot be minted here; that path is covered by the backend's real-Mongo suite and the app's stubbed-sign-in tests.)
// Run: tool/run_real_e2e.sh integration_test/real_backend_owner_unlock_test.dart
// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response, FormData, MultipartFile;
import 'package:integration_test/integration_test.dart';
import 'package:solvexo_pos/app/data/models/common_models/social_login_model.dart';
import 'package:solvexo_pos/app/data/repositories/auth_repository.dart';
import 'package:solvexo_pos/app/data/services/owner_reauth.dart';
import 'package:solvexo_pos/app/data/services/owner_session.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/modules/pos_device/views/owner_gate_view.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

import 'support/real_backend.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const dark = String.fromEnvironment('SHOT_THEME') == 'dark';

  testWidgets(
    'password owner: methods, capabilities, unlock prompt, password unlock, bogus Google token',
    (t) async {
      final owner = await Api.ownerLogin(ownerEmail, ownerPassword);
      final store = await owner.mainStore();
      await owner.revokeAllDevices(store.storeId);
      final till = await Till.boot(
        storeId: store.storeId,
        registerId: store.registerId,
      );
      expect((await till.setUpDevice(name: 'Owner unlock e2e')).name, 'ok');

      // the real sign-in response carried the methods
      expect(await AppPreferences.getOwnerReauthMethods(), ['password']);
      // the till (device token only) can ask again
      expect(await AuthRepository().refreshOwnerReauthMethods(), ['password']);
      // the backend announces the feature
      await ServerCapabilities.refresh();
      expect(ServerCapabilities.releaseTwo.value, isTrue);
      expect(ServerCapabilities.features, contains(OwnerReauth.feature));

      // a bogus provider token: refused with OUR code, not mistaken for an older backend
      final r = await AuthRepository().verifyOwnerProvider(
        credential: const SocialLoginModel(
          authProvider: 'google',
          socialId: 'x',
          userName: 'x',
          token: 'bogus',
        ),
        storeId: store.storeId,
      );
      expect(r.token, isNull);
      expect(r.problem, OwnerReauthProblem.other);

      // the real unlock prompt
      await t.pumpWidget(
        GetMaterialApp(
          theme: dark ? AppTheme.dark : AppTheme.light,
          home: const OwnerGateView(),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const Key('ownerGatePassword')), findsOneWidget);
      expect(find.byKey(const Key('ownerGateGoogle')), findsNothing);
      print('SHOT owner_unlock_real_password');

      await t.enterText(
        find.byKey(const Key('ownerGatePassword')),
        'definitely-wrong',
      );
      await t.tap(find.byKey(const Key('ownerGateContinue')));
      for (
        var i = 0;
        i < 40 && find.text('That password did not work.').evaluate().isEmpty;
        i++
      ) {
        await t.pump(const Duration(milliseconds: 250));
      }
      expect(find.text('That password did not work.'), findsOneWidget);
      expect(OwnerSession.isActive, isFalse);

      await t.enterText(
        find.byKey(const Key('ownerGatePassword')),
        ownerPassword,
      );
      await t.tap(find.byKey(const Key('ownerGateContinue')));
      for (var i = 0; i < 40 && !OwnerSession.isActive; i++) {
        await t.pump(const Duration(milliseconds: 250));
      }
      expect(
        OwnerSession.isActive,
        isTrue,
        reason: 'the password path still unlocks',
      );
      expect(
        await AppPreferences.getAccessTokenAsync(),
        isNot(OwnerSession.token),
        reason: 'the owner JWT is memory-only; the device token stays stored',
      );

      OwnerSession.end();
      await till.dispose();
    },
  );
}
