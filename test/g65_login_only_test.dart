// G6.5 — the POS app is login-only: no sign-up / store-creation / seller-onboarding route, screen or API call; Apple sign-in is
// behind the build flag; every sign-in outcome ends in one clear message and never in a creation flow.
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response, FormData, MultipartFile;
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/common_models/social_login_model.dart';
import 'package:solvexo_pos/app/data/repositories/auth_repository.dart';
import 'package:solvexo_pos/app/data/repositories/pos_subscription_repository.dart';
import 'package:solvexo_pos/app/data/repositories/seller_repository.dart';
import 'package:solvexo_pos/app/data/services/social_auth_service.dart';
import 'package:solvexo_pos/app/modules/pos_login/controllers/pos_login_controller.dart';
import 'package:solvexo_pos/app/modules/pos_login/views/pos_login_view.dart';
import 'package:solvexo_pos/app/modules/seller_stores/controllers/seller_stores_controller.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/config/app_env.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/sound_util.dart';

class MockAuthRepo extends Mock implements AuthRepository {}

class MockSocial extends Mock implements SocialAuthService {}

class MockSeller extends Mock implements SellerRepository {}

class MockSub extends Mock implements PosSubscriptionRepository {}

DioException _dio(int? status, {Map<String, dynamic>? body, DioExceptionType type = DioExceptionType.badResponse}) {
  final req = RequestOptions(path: '/x');
  return DioException(
    requestOptions: req,
    type: type,
    response: status == null ? null : Response(requestOptions: req, statusCode: status, data: body),
  );
}

Widget _app(Widget home) => GetMaterialApp(
  theme: AppTheme.light,
  getPages: [for (final r in [Routes.posLogin, Routes.sellerStores]) GetPage(name: r, page: () => const Scaffold(body: SizedBox.shrink()))],
  home: home,
);

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;

  setUpAll(() {
    registerFallbackValue(const SocialLoginModel(authProvider: 'google', socialId: 'x', userName: 'x'));
  });
  setUp(() {
    SoundUtil.enabled = false;
    SharedPreferences.setMockInitialValues({'pos_sound_effects': false});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );
    PosLoginController.pendingNotice = null;
  });
  tearDown(() {
    AppEnv.debugAppleSignInOverride = null;
    Get.reset();
  });

  group('guard: the app has no way to create an account or a store', () {
    final libFiles = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')).toList();
    String src(File f) => f.readAsStringSync();

    test('no seller-onboarding / sign-up / store-creation module exists', () {
      expect(Directory('lib/app/modules/seller_onboarding').existsSync(), isFalse);
      final offenders = libFiles.where((f) => RegExp(r'seller_onboarding|signup|sign_up|register_seller|store_creation').hasMatch(f.path)).map((f) => f.path);
      expect(offenders, isEmpty);
    });

    test('no route leads to sign-up, seller onboarding or store creation', () {
      final routes = src(File('lib/app/routes/app_routes.dart'));
      expect(routes.toLowerCase(), isNot(contains('sellerOnboarding'.toLowerCase())));
      expect(routes.toLowerCase(), isNot(contains('signup')));
      expect(routes.toLowerCase(), isNot(contains('create-store')));
      for (final page in AppPages.routes) {
        final n = (page.name).toLowerCase();
        expect(n.contains('signup') || n.contains('sign-up') || n.contains('seller/onboarding') || n.contains('create-store'), isFalse, reason: page.name);
      }
    });

    test('no API call can create an account or a store', () {
      final api = src(File('lib/app/network/api_constaints.dart'));
      for (final forbidden in ['auth/register', 'create-store', 'auth/verifyOtp', 'enabled-currencies', 'suggest-location']) {
        expect(api, isNot(contains(forbidden)), reason: forbidden);
      }
      final all = libFiles.map(src).join('\n');
      for (final forbidden in ['ApiConstants.register', 'ApiConstants.createStore', 'ApiConstants.verifyOtp', 'createStore(', 'Routes.sellerOnboarding']) {
        expect(all, isNot(contains(forbidden)), reason: forbidden);
      }
    });

    test('no deep link / URL scheme is registered that could open a sign-up', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, isNot(contains('android:scheme')), reason: 'no deep-link intent filter');
      expect(RegExp('<intent-filter>').allMatches(manifest).length, 1, reason: 'only the MAIN / LAUNCHER filter');
      // iOS: the single URL scheme is Google Sign-In's reversed client id (the OAuth callback); it opens no screen.
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      final schemes = RegExp(r'<key>CFBundleURLSchemes</key>\s*<array>(.*?)</array>', dotAll: true).allMatches(plist).expand((m) => RegExp(r'<string>(.*?)</string>').allMatches(m.group(1)!)).map((m) => m.group(1)!);
      expect(schemes, isNotEmpty);
      expect(schemes.every((x) => x.startsWith('com.googleusercontent.apps.')), isTrue, reason: '$schemes');
      expect(plist, isNot(contains('associated-domains')));
    });
  });

  group('sign-in screen', () {
    testWidgets('Apple button is ABSENT while appleSignInEnabled is off (the default); email + Google + the no-account line show', (t) async {
      expect(AppEnv.appleSignInEnabled, isFalse);
      Get.put(PosLoginController(authRepository: MockAuthRepo(), socialAuth: MockSocial()));
      await t.pumpWidget(_app(const PosLoginView()));
      await _settle(t);
      expect(find.byType(AppleSignInButton), findsNothing);
      expect(find.textContaining('Apple'), findsNothing);
      expect(find.byType(GoogleSignInButton), findsOneWidget);
      expect(find.byType(TextFormField), findsNWidgets(2));
      expect(find.byKey(const Key('noAccountHint')), findsOneWidget);
      expect(find.textContaining('Create your account and store on Solvexo'), findsOneWidget);
      // text only: no sign-up link is defined in the app's config
      expect(find.byType(TextButton), findsNothing);
    });

    testWidgets('Apple button is PRESENT when the flag is on, and starts Apple sign-in', (t) async {
      AppEnv.debugAppleSignInOverride = true;
      final social = MockSocial();
      when(() => social.signInWithApple()).thenAnswer((_) async => null);
      Get.put(PosLoginController(authRepository: MockAuthRepo(), socialAuth: social));
      await t.pumpWidget(_app(const PosLoginView()));
      await _settle(t);
      expect(find.byType(AppleSignInButton), findsOneWidget);
      await t.ensureVisible(find.byType(AppleSignInButton));
      await t.tap(find.byType(AppleSignInButton));
      await _settle(t);
      verify(() => social.signInWithApple()).called(1);
    });

    testWidgets('unknown Google account (ACCOUNT_NOT_FOUND) → "No Solvexo account" message, no session, no navigation', (t) async {
      final auth = MockAuthRepo();
      final social = MockSocial();
      when(() => social.signInWithGoogle()).thenAnswer((_) async => const SocialLoginModel(authProvider: 'google', socialId: 'g', userName: 'N', token: 't'));
      when(() => auth.socialLogin(any())).thenThrow(SignInFailure.fromDio(_dio(401, body: {'code': 'ACCOUNT_NOT_FOUND', 'message': 'x'}), password: false));
      final c = Get.put(PosLoginController(authRepository: auth, socialAuth: social));
      await t.pumpWidget(_app(const PosLoginView()));
      await _settle(t);
      await t.ensureVisible(find.byType(GoogleSignInButton));
      await t.tap(find.byType(GoogleSignInButton));
      await _settle(t);
      expect(c.notice.value, SignInFailure.noAccountMessage);
      expect(find.byKey(const Key('signInNotice')), findsOneWidget);
      expect(find.textContaining('No Solvexo account found'), findsWidgets);
      expect(Get.currentRoute, isNot(Routes.sellerStores));
    });

    testWidgets('wrong password shows its own message', (t) async {
      final auth = MockAuthRepo();
      when(() => auth.loginOrThrow(email: any(named: 'email'), password: any(named: 'password'))).thenThrow(SignInFailure.fromDio(_dio(401, body: {'message': 'Invalid email or password'}), password: true));
      final c = Get.put(PosLoginController(authRepository: auth, socialAuth: MockSocial()));
      c.emailController.text = 'a@b.co';
      c.passwordController.text = 'nope';
      await c.loginWithEmail();
      expect(c.notice.value, contains('Wrong email or password'));
    });
  });

  group('failure mapping', () {
    test('ACCOUNT_NOT_FOUND', () => expect(SignInFailure.fromDio(_dio(401, body: {'code': 'ACCOUNT_NOT_FOUND'}), password: false).problem, SignInProblem.accountNotFound));
    test('suspended / inactive account keeps the server wording', () {
      final f = SignInFailure.fromDio(_dio(401, body: {'message': 'This account has been suspended. Please contact support.'}), password: true);
      expect(f.problem, SignInProblem.accountBlocked);
      expect(f.message, contains('suspended'));
    });
    test('network error', () => expect(SignInFailure.fromDio(_dio(null, type: DioExceptionType.connectionError), password: true).problem, SignInProblem.network));
    test('wrong password only for the password request', () {
      expect(SignInFailure.fromDio(_dio(401, body: {'message': 'Invalid'}), password: true).problem, SignInProblem.wrongPassword);
      expect(SignInFailure.fromDio(_dio(401, body: {'message': 'Invalid Google token'}), password: false).problem, SignInProblem.other);
    });
    test("today's production backend (no login-only mode) answers success + isNewUser:true → treated as no account", () {
      expect(AuthRepository.isNewAccountResponse({'success': true, 'data': {'isNewUser': true}}), isTrue);
      expect(AuthRepository.isNewAccountResponse({'success': true, 'data': {'isNewUser': false}}), isFalse);
      expect(AuthRepository.isNewAccountResponse({'success': true, 'data': {}}), isFalse);
    });
  });

  group('after sign-in: the store list', () {
    SellerStoresController make(MockSeller seller, MockAuthRepo auth) {
      final sub = MockSub();
      return SellerStoresController(sellerRepository: seller, posSubscriptionRepository: sub, authRepository: auth);
    }

    testWidgets('an account with NO store → "create your store on Solvexo first", signed out, back at sign-in (no creation flow)', (t) async {
      await t.pumpWidget(_app(const SizedBox.shrink()));
      final seller = MockSeller();
      final auth = MockAuthRepo();
      when(() => seller.fetchMyStores()).thenAnswer((_) async => const MyStoresResult([]));
      when(() => auth.logout()).thenAnswer((_) async {});
      final c = make(seller, auth);
      c.onInit();
      await t.pump(const Duration(milliseconds: 50));
      verify(() => auth.logout()).called(1);
      expect(PosLoginController.pendingNotice, SellerStoresController.noStoreMessage);
      expect(PosLoginController.pendingNotice, contains('Create your store on Solvexo first'));
    });

    testWidgets('an account whose stores it cannot access (403) → signed out with the access message', (t) async {
      await t.pumpWidget(_app(const SizedBox.shrink()));
      final seller = MockSeller();
      final auth = MockAuthRepo();
      when(() => seller.fetchMyStores()).thenAnswer((_) async => const MyStoresResult([], MyStoresFailure.forbidden));
      when(() => auth.logout()).thenAnswer((_) async {});
      make(seller, auth).onInit();
      await t.pump(const Duration(milliseconds: 50));
      verify(() => auth.logout()).called(1);
      expect(PosLoginController.pendingNotice, SellerStoresController.noAccessMessage);
    });

    testWidgets('a network error is NOT "no store": nobody is signed out; a retry message shows', (t) async {
      await t.pumpWidget(_app(const SizedBox.shrink()));
      final seller = MockSeller();
      final auth = MockAuthRepo();
      when(() => seller.fetchMyStores()).thenAnswer((_) async => const MyStoresResult([], MyStoresFailure.network));
      final c = make(seller, auth);
      c.onInit();
      await t.pump(const Duration(milliseconds: 50));
      verifyNever(() => auth.logout());
      expect(c.loadError.value, contains('No internet'));
      expect(PosLoginController.pendingNotice, isNull);
    });

    testWidgets('the sign-in screen shows the notice left by the sign-out', (t) async {
      PosLoginController.pendingNotice = SellerStoresController.noStoreMessage;
      Get.put(PosLoginController(authRepository: MockAuthRepo(), socialAuth: MockSocial()));
      await t.pumpWidget(_app(const PosLoginView()));
      await _settle(t);
      expect(find.byKey(const Key('signInNotice')), findsOneWidget);
      expect(find.textContaining('Create your store on Solvexo first'), findsOneWidget);
    });
  });
}
