// G6.7 — owner access for Google sign-in accounts: the owner unlock prompt shows only the methods the account has; Google runs a fresh sign-in
// and the server decides; a wrong Google account, a cancel, no network and an older backend each end in one clear message; the password path
// is untouched.
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response, FormData, MultipartFile;
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/common_models/auth_response_model.dart';
import 'package:solvexo_pos/app/data/models/common_models/social_login_model.dart';
import 'package:solvexo_pos/app/data/repositories/auth_repository.dart';
import 'package:solvexo_pos/app/data/services/owner_reauth.dart';
import 'package:solvexo_pos/app/data/services/owner_session.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/data/services/social_auth_service.dart';
import 'package:solvexo_pos/app/modules/pos_device/views/owner_gate_view.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

class MockAuth extends Mock implements AuthRepository {}

class MockSocial extends Mock implements SocialAuthService {}

const _google = SocialLoginModel(
  authProvider: 'google',
  socialId: 'g-1',
  userName: 'Olive',
  token: 'ID-TOKEN',
);
const _apple = SocialLoginModel(
  authProvider: 'apple',
  socialId: 'a-1',
  userName: 'Olive',
  token: 'APPLE-TOKEN',
);

Future<void> _open(
  WidgetTester t, {
  required MockAuth auth,
  MockSocial? social,
  List<String>? methods,
  String? signedInWith,
  bool online = true,
  bool apple = false,
}) async {
  SharedPreferences.setMockInitialValues({
    'user_email': 'owner@x.com',
    'store_id': 's1',
    if (methods != null) 'owner_reauth_methods': methods,
    if (signedInWith != null) 'sign_in_method': signedInWith,
  });
  await t.pumpWidget(
    GetMaterialApp(
      theme: AppTheme.light,
      home: OwnerGateView(
        authRepository: auth,
        socialAuth: social,
        isOnline: () => online,
        appleEnabled: apple,
      ),
    ),
  );
  await t.pump(const Duration(milliseconds: 80));
  await t.pump(const Duration(milliseconds: 80));
}

DioException _dio(int? status, [Map<String, dynamic>? body]) {
  final req = RequestOptions(path: '/api/auth/login');
  return DioException(
    requestOptions: req,
    type: status == null
        ? DioExceptionType.connectionError
        : DioExceptionType.badResponse,
    response: status == null
        ? null
        : Response(requestOptions: req, statusCode: status, data: body),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Get.testMode = true;
  late MockAuth auth;
  late MockSocial social;

  setUpAll(() {
    registerFallbackValue(_google);
  });
  setUp(() {
    OwnerSession.end();
    ServerCapabilities.resetForTest();
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features.assignAll({'productPage', OwnerReauth.feature});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null,
        );
    auth = MockAuth();
    social = MockSocial();
    when(() => auth.refreshOwnerReauthMethods()).thenAnswer((_) async => null);
  });
  tearDown(() {
    OwnerSession.end();
    ServerCapabilities.resetForTest();
    Get.reset();
  });

  group('each method is shown only when the account has it', () {
    testWidgets('password only: the password field, no Google', (t) async {
      await _open(t, auth: auth, methods: ['password']);
      expect(find.byKey(const Key('ownerGatePassword')), findsOneWidget);
      expect(find.byKey(const Key('ownerGateGoogle')), findsNothing);
      expect(find.byKey(const Key('ownerGateApple')), findsNothing);
    });

    testWidgets('Google only: "Continue with Google", no password field', (
      t,
    ) async {
      await _open(t, auth: auth, methods: ['google']);
      expect(find.byKey(const Key('ownerGateGoogle')), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.byKey(const Key('ownerGatePassword')), findsNothing);
      expect(find.byKey(const Key('ownerGateContinue')), findsNothing);
    });

    testWidgets('both: both are offered', (t) async {
      await _open(t, auth: auth, methods: ['password', 'google']);
      expect(find.byKey(const Key('ownerGatePassword')), findsOneWidget);
      expect(find.byKey(const Key('ownerGateGoogle')), findsOneWidget);
    });

    testWidgets('Apple only when the Apple flag is on', (t) async {
      await _open(t, auth: auth, methods: ['apple'], apple: false);
      expect(find.byKey(const Key('ownerGateApple')), findsNothing);
      await _open(t, auth: auth, methods: ['password', 'apple'], apple: true);
      expect(find.byKey(const Key('ownerGateApple')), findsOneWidget);
    });

    testWidgets(
      'nothing known (a till signed in before this existed): the password, as before',
      (t) async {
        await _open(t, auth: auth);
        expect(find.byKey(const Key('ownerGatePassword')), findsOneWidget);
        expect(find.byKey(const Key('ownerGateGoogle')), findsNothing);
      },
    );

    testWidgets(
      'nothing cached but the owner signed in with Google: Google is offered',
      (t) async {
        await _open(t, auth: auth, signedInWith: 'google');
        expect(find.byKey(const Key('ownerGateGoogle')), findsOneWidget);
      },
    );

    testWidgets('the server’s fresh answer replaces what was cached', (
      t,
    ) async {
      when(
        () => auth.refreshOwnerReauthMethods(),
      ).thenAnswer((_) async => ['password', 'google']);
      await _open(t, auth: auth, methods: ['password']);
      expect(find.byKey(const Key('ownerGateGoogle')), findsOneWidget);
    });
  });

  group('Google', () {
    testWidgets(
      'success: a fresh Google sign-in is sent with the till’s store and the owner session starts',
      (t) async {
        when(() => social.signInWithGoogle()).thenAnswer((_) async => _google);
        when(
          () => auth.verifyOwnerProvider(
            credential: any(named: 'credential'),
            storeId: any(named: 'storeId'),
            deviceId: any(named: 'deviceId'),
          ),
        ).thenAnswer((_) async => const OwnerReauthResult.session('OWNER-JWT'));
        await _open(t, auth: auth, social: social, methods: ['google']);
        await t.tap(find.byKey(const Key('ownerGateGoogle')));
        await t.pump(const Duration(milliseconds: 80));
        expect(OwnerSession.token, 'OWNER-JWT');
        verify(
          () => auth.verifyOwnerProvider(
            credential: _google,
            storeId: 's1',
            deviceId: null,
          ),
        ).called(1);
      },
    );

    testWidgets(
      'a different Google account: the clear message, nothing unlocks',
      (t) async {
        when(() => social.signInWithGoogle()).thenAnswer((_) async => _google);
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
        await _open(t, auth: auth, social: social, methods: ['google']);
        await t.tap(find.byKey(const Key('ownerGateGoogle')));
        await t.pump(const Duration(milliseconds: 80));
        expect(
          find.text("This isn't the Google account that owns this store"),
          findsOneWidget,
        );
        expect(OwnerSession.isActive, isFalse);
        expect(
          find.byKey(const Key('ownerGateGoogle')),
          findsOneWidget,
          reason: 'the owner can try the right account',
        );
      },
    );

    testWidgets(
      'cancelling the Google sheet: no message, nothing sent, nothing unlocked',
      (t) async {
        when(() => social.signInWithGoogle()).thenAnswer((_) async => null);
        await _open(t, auth: auth, social: social, methods: ['google']);
        await t.tap(find.byKey(const Key('ownerGateGoogle')));
        await t.pump(const Duration(milliseconds: 80));
        expect(find.byKey(const Key('ownerGateProviderError')), findsNothing);
        expect(OwnerSession.isActive, isFalse);
        verifyNever(
          () => auth.verifyOwnerProvider(
            credential: any(named: 'credential'),
            storeId: any(named: 'storeId'),
            deviceId: any(named: 'deviceId'),
          ),
        );
      },
    );

    testWidgets('Google itself fails: one plain message', (t) async {
      when(() => social.signInWithGoogle()).thenThrow(StateError('boom'));
      await _open(t, auth: auth, social: social, methods: ['google']);
      await t.tap(find.byKey(const Key('ownerGateGoogle')));
      await t.pump(const Duration(milliseconds: 80));
      expect(
        find.text('Google sign-in failed. Please try again.'),
        findsOneWidget,
      );
    });

    testWidgets(
      'network error after the Google step: says it needs the internet, the screen stays usable',
      (t) async {
        when(() => social.signInWithGoogle()).thenAnswer((_) async => _google);
        when(
          () => auth.verifyOwnerProvider(
            credential: any(named: 'credential'),
            storeId: any(named: 'storeId'),
            deviceId: any(named: 'deviceId'),
          ),
        ).thenAnswer(
          (_) async =>
              const OwnerReauthResult.failed(OwnerReauthProblem.network),
        );
        await _open(
          t,
          auth: auth,
          social: social,
          methods: ['password', 'google'],
        );
        await t.tap(find.byKey(const Key('ownerGateGoogle')));
        await t.pump(const Duration(milliseconds: 80));
        expect(find.byKey(const Key('ownerGateOffline')), findsOneWidget);
        expect(find.text(OwnerReauth.offlineMessage), findsOneWidget);
        expect(
          find.byType(BackButton),
          findsOneWidget,
          reason: 'the owner can leave and keep using the till',
        );
        expect(find.byKey(const Key('ownerGatePassword')), findsOneWidget);
        expect(OwnerSession.isActive, isFalse);
      },
    );

    testWidgets(
      'offline before trying: no Google sheet is opened, same message',
      (t) async {
        await _open(
          t,
          auth: auth,
          social: social,
          methods: ['google'],
          online: false,
        );
        await t.tap(find.byKey(const Key('ownerGateGoogle')));
        await t.pump(const Duration(milliseconds: 80));
        expect(find.byKey(const Key('ownerGateOffline')), findsOneWidget);
        verifyNever(() => social.signInWithGoogle());
      },
    );

    testWidgets('two-factor owner: the same code step as after the password', (
      t,
    ) async {
      when(() => social.signInWithGoogle()).thenAnswer((_) async => _google);
      when(
        () => auth.verifyOwnerProvider(
          credential: any(named: 'credential'),
          storeId: any(named: 'storeId'),
          deviceId: any(named: 'deviceId'),
        ),
      ).thenAnswer((_) async => const OwnerReauthResult.challenge('CHALLENGE'));
      await _open(t, auth: auth, social: social, methods: ['google']);
      await t.tap(find.byKey(const Key('ownerGateGoogle')));
      await t.pump(const Duration(milliseconds: 80));
      expect(find.textContaining('6-digit code'), findsOneWidget);
      expect(OwnerSession.isActive, isFalse);
    });

    testWidgets('Apple: same pattern, own message for a wrong account', (
      t,
    ) async {
      when(() => social.signInWithApple()).thenAnswer((_) async => _apple);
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
      await _open(
        t,
        auth: auth,
        social: social,
        methods: ['apple'],
        apple: true,
      );
      await t.tap(find.byKey(const Key('ownerGateApple')));
      await t.pump(const Duration(milliseconds: 80));
      expect(find.text(OwnerReauth.wrongAppleAccountMessage), findsOneWidget);
    });
  });

  group('older backend', () {
    for (final older in <String, void Function()>{
      'release #1 (no capabilities route)': () =>
          ServerCapabilities.releaseTwo.value = false,
      'release #2 without owner-reauth-google': () =>
          ServerCapabilities.features.assignAll({'productPage'}),
    }.entries) {
      testWidgets(
        'Google-only owner on ${older.key}: a clear message, no button, no crash',
        (t) async {
          older.value();
          await _open(t, auth: auth, social: social, methods: ['google']);
          expect(find.byKey(const Key('ownerGateOlderServer')), findsOneWidget);
          expect(find.text(OwnerReauth.olderServerMessage), findsOneWidget);
          expect(find.byKey(const Key('ownerGateGoogle')), findsNothing);
          expect(find.byKey(const Key('ownerGatePassword')), findsNothing);
          expect(tester(t), isNull);
        },
      );

      testWidgets('password owner on ${older.key}: exactly as today', (
        t,
      ) async {
        older.value();
        await _open(t, auth: auth, methods: ['password']);
        expect(find.byKey(const Key('ownerGateOlderServer')), findsNothing);
        expect(find.byKey(const Key('ownerGatePassword')), findsOneWidget);
      });
    }

    testWidgets(
      'methods only inferred from how they signed in: the message, plus a way to reveal the password',
      (t) async {
        ServerCapabilities.releaseTwo.value = false;
        await _open(t, auth: auth, signedInWith: 'google');
        expect(find.byKey(const Key('ownerGateOlderServer')), findsOneWidget);
        await t.ensureVisible(find.byKey(const Key('ownerGateIHavePassword')));
        await t.tap(find.byKey(const Key('ownerGateIHavePassword')));
        await t.pump(const Duration(milliseconds: 50));
        expect(find.byKey(const Key('ownerGatePassword')), findsOneWidget);
      },
    );

    testWidgets(
      'the server answers a real attempt like an older one: the message appears and the button goes away',
      (t) async {
        ServerCapabilities.releaseTwo.value = null; // not probed yet
        when(() => social.signInWithGoogle()).thenAnswer((_) async => _google);
        when(
          () => auth.verifyOwnerProvider(
            credential: any(named: 'credential'),
            storeId: any(named: 'storeId'),
            deviceId: any(named: 'deviceId'),
          ),
        ).thenAnswer(
          (_) async =>
              const OwnerReauthResult.failed(OwnerReauthProblem.olderServer),
        );
        await _open(t, auth: auth, social: social, methods: ['google']);
        await t.tap(find.byKey(const Key('ownerGateGoogle')));
        await t.pump(const Duration(milliseconds: 80));
        expect(find.byKey(const Key('ownerGateOlderServer')), findsOneWidget);
        expect(find.byKey(const Key('ownerGateGoogle')), findsNothing);
      },
    );
  });

  group('password path unchanged', () {
    testWidgets(
      'wrong password refused, right one unlocks; the provider repository call is never made',
      (t) async {
        when(
          () => auth.verifyOwnerPassword(email: 'owner@x.com', password: 'bad'),
        ).thenAnswer((_) async => null);
        when(
          () =>
              auth.verifyOwnerPassword(email: 'owner@x.com', password: 'good'),
        ).thenAnswer((_) async => 'OWNER-JWT');
        await _open(t, auth: auth, methods: ['password']);
        await t.enterText(find.byKey(const Key('ownerGatePassword')), 'bad');
        await t.tap(find.byKey(const Key('ownerGateContinue')));
        await t.pump(const Duration(milliseconds: 50));
        expect(find.text('That password did not work.'), findsOneWidget);
        await t.enterText(find.byKey(const Key('ownerGatePassword')), 'good');
        await t.tap(find.byKey(const Key('ownerGateContinue')));
        await t.pump(const Duration(milliseconds: 50));
        expect(OwnerSession.token, 'OWNER-JWT');
        verifyNever(
          () => auth.verifyOwnerProvider(
            credential: any(named: 'credential'),
            storeId: any(named: 'storeId'),
            deviceId: any(named: 'deviceId'),
          ),
        );
      },
    );

    testWidgets(
      'offline: the password is not sent and the screen says it needs the internet',
      (t) async {
        await _open(t, auth: auth, methods: ['password'], online: false);
        await t.enterText(find.byKey(const Key('ownerGatePassword')), 'good');
        await t.tap(find.byKey(const Key('ownerGateContinue')));
        await t.pump(const Duration(milliseconds: 50));
        expect(find.byKey(const Key('ownerGateOffline')), findsOneWidget);
        verifyNever(
          () => auth.verifyOwnerPassword(
            email: any(named: 'email'),
            password: any(named: 'password'),
          ),
        );
      },
    );
  });

  group('pure pieces', () {
    test(
      'server codes → problems; an answer without one of our codes means an older backend',
      () {
        expect(
          OwnerReauth.classify(403, {'code': 'OWNER_REAUTH_WRONG_ACCOUNT'}),
          OwnerReauthProblem.wrongAccount,
        );
        expect(
          OwnerReauth.classify(401, {'code': 'OWNER_REAUTH_STALE'}),
          OwnerReauthProblem.stale,
        );
        expect(
          OwnerReauth.classify(401, {'code': 'OWNER_REAUTH_REUSED'}),
          OwnerReauthProblem.reused,
        );
        expect(
          OwnerReauth.classify(429, {'code': 'OWNER_REAUTH_RATE_LIMITED'}),
          OwnerReauthProblem.rateLimited,
        );
        expect(
          OwnerReauth.classify(401, {'code': 'OWNER_REAUTH_INVALID_TOKEN'}),
          OwnerReauthProblem.other,
        );
        expect(
          OwnerReauth.classify(400, {
            'message': [
              'email must be an email',
              'password should not be empty',
            ],
          }),
          OwnerReauthProblem.olderServer,
        );
        expect(
          OwnerReauth.classify(404, {'message': 'Cannot POST'}),
          OwnerReauthProblem.olderServer,
        );
        expect(OwnerReauth.classify(500, null), OwnerReauthProblem.other);
      },
    );

    test(
      'the sign-in response’s methods are parsed; absent on an older server',
      () {
        Map<String, dynamic> body(Map<String, dynamic> user) => {
          'success': true,
          'data': {
            'user': {
              'id': 'u1',
              'name': 'O',
              'email': 'o@x.com',
              'role': 'seller',
              ...user,
            },
            'token': {'accessToken': 'a', 'refreshToken': 'r'},
          },
        };
        expect(
          AuthResponseModel.fromJson(
            body({
              'reauthMethods': ['password', 'google'],
            }),
          ).reauthMethods,
          ['password', 'google'],
        );
        expect(AuthResponseModel.fromJson(body({})).reauthMethods, isNull);
      },
    );

    test(
      'methods fall back: cached list, then how they signed in, then the password',
      () async {
        SharedPreferences.setMockInitialValues({});
        expect((await OwnerReauth.resolve()).methods, ['password']);
        await AppPreferences.setSignInMethod('google');
        var r = await OwnerReauth.resolve();
        expect(r.methods, ['google']);
        expect(r.authoritative, isFalse);
        await AppPreferences.setOwnerReauthMethods(['password', 'google']);
        r = await OwnerReauth.resolve();
        expect(r.methods, ['password', 'google']);
        expect(r.authoritative, isTrue);
      },
    );

    test(
      'unknown capabilities are optimistic; a release without the feature is not',
      () {
        ServerCapabilities.releaseTwo.value = null;
        expect(OwnerReauth.serverSupports(), isTrue);
        ServerCapabilities.releaseTwo.value = true;
        ServerCapabilities.features.assignAll({'productPage'});
        expect(OwnerReauth.serverSupports(), isFalse);
        ServerCapabilities.features.add(OwnerReauth.feature);
        expect(OwnerReauth.serverSupports(), isTrue);
      },
    );
  });

  test(
    'DioException shapes the repository sees map as expected (offline vs rejected)',
    () {
      expect(_dio(null).response, isNull);
      expect(
        OwnerReauth.classify(
          _dio(403, {
            'code': 'OWNER_REAUTH_WRONG_ACCOUNT',
          }).response!.statusCode,
          _dio(403, {'code': 'OWNER_REAUTH_WRONG_ACCOUNT'}).response!.data,
        ),
        OwnerReauthProblem.wrongAccount,
      );
    },
  );
}

Object? tester(WidgetTester t) => t.takeException();
