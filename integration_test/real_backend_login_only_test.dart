// G6.5 — REAL end-to-end: the POS app is login-only. Against the real local backend:
//  • an email that has no Solvexo account → "Wrong email or password", no session, and NO account is created;
//  • an owner who exists but has NO store → signed in, then told to create the store on Solvexo first, signed out again,
//    back on the sign-in screen with that message — never a creation flow.
// (Google / Apple sign-in cannot be driven here — they need a real provider token; the login-only rule for them is covered by the
// backend's own real-Mongo suite, src/auth/pos-login-only.integration.spec.ts.)
// Run: tool/run_real_e2e.sh integration_test/real_backend_login_only_test.dart
// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response, FormData, MultipartFile;
import 'package:integration_test/integration_test.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/main.dart' as app;
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

import 'support/real_backend.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpUntil(WidgetTester t, bool Function() cond, {Duration timeout = const Duration(seconds: 45), String? what}) async {
    final end = DateTime.now().add(timeout);
    while (!cond()) {
      if (DateTime.now().isAfter(end)) fail('timed out waiting for ${what ?? 'condition'} (route: ${Get.currentRoute})');
      await t.pump(const Duration(milliseconds: 250));
    }
  }

  Finder field(String label) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);

  Future<void> boot(WidgetTester t) async {
    await AppPreferences.clearPreference();
    await AppPreferences.setPosSoundEffects(false);
    await AppPreferences.setHasSeenOnboarding(true);
    app.main();
    await t.pump();
    await pumpUntil(t, () => field('Email').evaluate().isNotEmpty, what: 'the sign-in screen');
  }

  Future<void> signIn(WidgetTester t, String email, String password) async {
    await t.enterText(field('Email'), email);
    await t.enterText(field('Password'), password);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Sign in').last);
  }

  testWidgets('an email with no Solvexo account: clear message, no session, no account created', (tester) async {
    final before = await Control.accountCount();
    await boot(tester);
    // the sign-in screen offers no sign-up and says where to create an account
    expect(find.textContaining('Create your account and store on Solvexo'), findsOneWidget);
    expect(find.textContaining('Sign up'), findsNothing);
    await signIn(tester, 'nobody-${DateTime.now().millisecondsSinceEpoch}@solvexo.dev', 'Whatever#12345');
    await pumpUntil(tester, () => find.byKey(const Key('signInNotice')).evaluate().isNotEmpty, what: 'the sign-in message');
    expect(find.textContaining('Wrong email or password'), findsOneWidget);
    expect(Get.currentRoute, isNot(Routes.sellerStores));
    expect(AppPreferences.cachedToken ?? '', isEmpty, reason: 'no session was kept');
    final after = await Control.accountCount();
    expect((after.sellers, after.users), (before.sellers, before.users), reason: 'signing in must never create an account');
    await AppPreferences.clearPreference();
  });

  testWidgets('an owner with NO store: told to create the store on Solvexo first, signed out, nothing created', (tester) async {
    final owner = await Control.storelessOwner();
    final before = await Control.accountCount();
    await boot(tester);
    await signIn(tester, owner['email'] as String, owner['password'] as String);
    await pumpUntil(
      tester,
      () => find.textContaining('Create your store on Solvexo first').evaluate().isNotEmpty,
      what: 'the "create your store on Solvexo first" message on the sign-in screen',
    );
    expect(Get.currentRoute, Routes.posLogin);
    expect(AppPreferences.cachedToken ?? '', isEmpty, reason: 'signed out again');
    expect(find.textContaining('Create New Store'), findsNothing);
    final after = await Control.accountCount();
    expect((after.sellers, after.users), (before.sellers, before.users), reason: 'no account or store flow was started');
    await AppPreferences.clearPreference();
  });
}
