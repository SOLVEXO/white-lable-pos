// FIX-10 — employee PIN sign-in on a till with NO internet: the sealed verifier (L2.3) now exists for every employee who signed in here while online;
// `offlogin.*` proofs; the PIN screen and the idle lock fall back to it only when the server is unreachable (never when it refused); lockout is shared.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/repositories/seller_repository.dart';
import 'package:solvexo_pos/app/data/services/idle_lock_service.dart';
import 'package:solvexo_pos/app/data/services/offline_approval_service.dart';
import 'package:solvexo_pos/app/modules/pos_pin_login/controllers/pos_pin_login_controller.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

class _MockPosRepo extends Mock implements PosRepository {}

class _MockSellerRepo extends Mock implements SellerRepository {}

final _secure = <String, String>{};
final _key = base64Encode(List.filled(32, 9));

void _mockSecureStorage() {
  _secure.clear();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async {
          final args = (call.arguments as Map?)?.cast<String, dynamic>() ?? {};
          switch (call.method) {
            case 'write':
              _secure[args['key'] as String] = args['value'] as String;
              return null;
            case 'read':
              return _secure[args['key'] as String];
            case 'delete':
              _secure.remove(args['key'] as String);
              return null;
            case 'readAll':
              return Map<String, String>.from(_secure);
            default:
              return null;
          }
        },
      );
}

OfflineApprovalService _svc([DateTime Function()? clock]) =>
    OfflineApprovalService(
      cipher: AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 7))),
      clock: clock,
      iterations: 1000,
    );

/// Cal (a CASHIER) and Mia (a manager) both signed in on this till while online; the approver list then gave their PIN versions.
Future<OfflineApprovalService> _ready([DateTime Function()? clock]) async {
  final s = _svc(clock);
  await s.rememberEmployee(
    storeId: 'st1',
    employeeId: 'e1',
    email: 'Cal@x.com',
    name: 'Cal',
    pin: '1234',
    role: 'cashier',
  );
  await s.rememberManager(
    storeId: 'st1',
    employeeId: 'm1',
    email: 'mia@x.com',
    name: 'Mia',
    pin: '4321',
  );
  await s.applyApproverList(
    storeId: 'st1',
    deviceKey: _key,
    approvers: [
      {
        'employeeId': 'e1',
        'role': 'cashier',
        'active': true,
        'pinVersion': 'pv-e1',
      },
      {
        'employeeId': 'm1',
        'role': 'manager',
        'active': true,
        'pinVersion': 'pv-m1',
      },
    ],
  );
  return s;
}

Map<String, dynamic> _payload(String token) =>
    (jsonDecode(
              utf8.decode(
                base64Url.decode(base64Url.normalize(token.split('.')[1])),
              ),
            )
            as Map)
        .cast<String, dynamic>();

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    Get.testMode = true;
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _mockSecureStorage();
  });

  group('the sealed verifier · sign-in', () {
    test(
      'a cashier who signed in here online can sign in offline: a login proof (k=login) the server can verify, capped by the server to cashier',
      () async {
        final now = DateTime(2026, 12, 28, 12);
        final s = await _ready(() => now);
        final r = await s.login(
          storeId: 'st1',
          email: ' CAL@x.com ',
          pin: '1234',
        );
        expect(r.ok, isTrue);
        expect([r.employeeId, r.name, r.role], ['e1', 'Cal', 'cashier']);
        expect(r.token!.split('.').first, 'offlogin');
        expect(_payload(r.token!), {
          'e': 'e1',
          's': 'st1',
          't': now.millisecondsSinceEpoch,
          'n': _payload(r.token!)['n'],
          'p': 'pv-e1',
          'k': 'login',
        });
      },
    );

    test(
      'a cashier can sign in but can NEVER approve; a manager can do both; a sign-in token is never an approval token',
      () async {
        final s = await _ready();
        expect(
          (await s.approve(
            storeId: 'st1',
            email: 'cal@x.com',
            pin: '1234',
          )).kind,
          'none',
        );
        final a = await s.approve(
          storeId: 'st1',
          email: 'mia@x.com',
          pin: '4321',
        );
        expect(a.token!.startsWith('offapp.'), isTrue);
        expect(_payload(a.token!).containsKey('k'), isFalse);
        expect(
          (await s.login(
            storeId: 'st1',
            email: 'mia@x.com',
            pin: '4321',
          )).token!.startsWith('offlogin.'),
          isTrue,
        );
        expect(await s.hasVerifiers('st1'), isTrue);
      },
    );

    test(
      'hasVerifiers is about MANAGERS only, so a till with only cashiers does not offer offline approval',
      () async {
        final s = _svc();
        await s.rememberEmployee(
          storeId: 'st1',
          employeeId: 'e1',
          email: 'cal@x.com',
          name: 'Cal',
          pin: '1234',
          role: 'cashier',
        );
        await s.applyApproverList(
          storeId: 'st1',
          deviceKey: _key,
          approvers: [
            {
              'employeeId': 'e1',
              'role': 'cashier',
              'active': true,
              'pinVersion': 'pv',
            },
          ],
        );
        expect(await s.hasVerifiers('st1'), isFalse);
        expect(await s.canLoginOffline('st1', 'cal@x.com'), isTrue);
      },
    );

    test(
      'never signed in here online (or the server has not confirmed the PIN version yet): no offline sign-in',
      () async {
        final s = _svc();
        expect(
          (await s.login(storeId: 'st1', email: 'cal@x.com', pin: '1234')).kind,
          'none',
        );
        await s.rememberEmployee(
          storeId: 'st1',
          employeeId: 'e1',
          email: 'cal@x.com',
          name: 'Cal',
          pin: '1234',
          role: 'cashier',
        );
        expect(
          (await s.login(storeId: 'st1', email: 'cal@x.com', pin: '1234')).kind,
          'none',
        ); // no device key / pin version yet
        expect(await s.canLoginOffline('st1', 'cal@x.com'), isFalse);
      },
    );

    test(
      '5 wrong PINs lock that employee (5 min, then longer); the lock is shared with approvals; a correct PIN is refused while locked',
      () async {
        var now = DateTime(2026, 12, 28, 12);
        final s = await _ready(() => now);
        for (var i = 4; i >= 1; i--) {
          final w = await s.login(
            storeId: 'st1',
            email: 'cal@x.com',
            pin: '0000',
          );
          expect([w.kind, w.attemptsLeft], ['wrong', i]);
        }
        expect(
          (await s.login(storeId: 'st1', email: 'cal@x.com', pin: '0000')).kind,
          'locked',
        );
        expect(
          (await s.login(storeId: 'st1', email: 'cal@x.com', pin: '1234')).kind,
          'locked',
        );
        expect(
          (await s.login(storeId: 'st1', email: 'mia@x.com', pin: '4321')).ok,
          isTrue,
        ); // someone else is not affected
        now = now.add(const Duration(minutes: 6));
        expect(
          (await s.login(storeId: 'st1', email: 'cal@x.com', pin: '1234')).ok,
          isTrue,
        );
      },
    );

    test(
      'removed when the employee is deactivated, deleted, or their PIN changed (learned at the next refresh); a revoked device wipes all',
      () async {
        final s = await _ready();
        expect(
          await s.applyApproverList(
            storeId: 'st1',
            deviceKey: _key,
            approvers: [
              {
                'employeeId': 'e1',
                'role': 'cashier',
                'active': false,
                'pinVersion': 'pv-e1',
              },
              {
                'employeeId': 'm1',
                'role': 'manager',
                'active': true,
                'pinVersion': 'CHANGED',
              },
            ],
          ),
          2,
        );
        expect(
          (await s.login(storeId: 'st1', email: 'cal@x.com', pin: '1234')).kind,
          'none',
        );
        expect(
          (await s.login(storeId: 'st1', email: 'mia@x.com', pin: '4321')).kind,
          'none',
        );
        final w = await _ready();
        await w.wipe();
        expect(await w.canLoginOffline('st1', 'cal@x.com'), isFalse);
      },
    );

    test(
      'the sealed blob holds neither the PIN nor the e-mail in the clear',
      () async {
        await _ready();
        final raw = (await SharedPreferences.getInstance()).getString(
          'pos_offline_approval_v1',
        )!;
        expect(raw.contains('1234') || raw.contains('cal@x.com'), isFalse);
      },
    );
  });

  group('the idle lock with no internet', () {
    late _MockPosRepo repo;
    late IdleLockService lock;

    setUp(() async {
      repo = _MockPosRepo();
      OfflineApprovalService.shared = await _ready();
      SharedPreferences.setMockInitialValues({
        'store_id': 'st1',
        'pos_employee_id': 'e1',
        'pos_employee_name': 'Cal',
        'pos_employee_email': 'cal@x.com',
        'pos_auto_lock_minutes': 5,
      });
      lock = IdleLockService(
        posRepository: repo,
        checkEvery: const Duration(days: 1),
        employeeSignedIn: () => true,
      );
      lock.onInit();
      await AppPreferences.setPosEmployeeToken('ONLINE-TOKEN');
      await lock.lock();
      when(() => repo.lastPinLoginUnreachable).thenReturn(true);
      when(
        () => repo.pinLogin(
          storeId: any(named: 'storeId'),
          email: any(named: 'email'),
          pin: any(named: 'pin'),
        ),
      ).thenAnswer(
        (_) async => (
          success: false,
          employee: null,
          activeSession: null,
          employeeToken: null,
          message: 'network',
        ),
      );
      when(() => repo.pinLogoutWith(any(), any())).thenAnswer((_) async {});
    });
    tearDown(() {
      lock.onClose();
      OfflineApprovalService.shared = OfflineApprovalService();
    });

    test(
      'the right PIN of the SAME employee unlocks and the session becomes an offline-authenticated one',
      () async {
        expect(await lock.unlock('1234'), UnlockResult.ok);
        expect(lock.locked.value, isFalse);
        expect(
          (await AppPreferences.getPosEmployeeToken())!.startsWith('offlogin.'),
          isTrue,
        );
      },
    );

    test(
      'a wrong PIN, or another employee\'s PIN, stays locked and nothing is adopted; an unknown PIN source (server refused) is not an offline path',
      () async {
        expect(await lock.unlock('9999'), UnlockResult.wrongPin);
        // Mia's PIN is checked against CAL's verifier only: it opens nothing
        expect(await lock.unlock('4321'), UnlockResult.wrongPin);
        expect(lock.locked.value, isTrue);
        expect(await AppPreferences.getPosEmployeeToken(), 'ONLINE-TOKEN');
        when(() => repo.lastPinLoginUnreachable).thenReturn(
          false,
        ); // the server answered (refused): never fall back to the verifier
        expect(await lock.unlock('1234'), UnlockResult.failed);
        expect(lock.locked.value, isTrue);
      },
    );

    test(
      'when the connection is back, an offline-authenticated session asks for the PIN once more (cart kept); an ordinary session is left alone',
      () async {
        await lock.unlock('1234');
        await lock.upgradeOfflineSession(online: false);
        expect(lock.locked.value, isFalse);
        await lock.upgradeOfflineSession(online: true);
        expect(lock.locked.value, isTrue);
        await AppPreferences.setPosEmployeeToken('ONLINE-AGAIN');
        lock.locked.value = false;
        await lock.upgradeOfflineSession(
          online: true,
        ); // already asked in this offline spell
        expect(lock.locked.value, isFalse);
      },
    );
  });

  group('the PIN screen with no internet', () {
    late _MockPosRepo posRepo;
    late PosPinLoginController c;

    setUp(() async {
      posRepo = _MockPosRepo();
      OfflineApprovalService.shared = await _ready();
      c = PosPinLoginController(
        posRepository: posRepo,
        sellerRepository: _MockSellerRepo(),
      );
      c.storeId.value = 'st1';
      c.registers.assignAll([
        {'id': 'r1', 'name': 'Front'},
      ]);
      c.selectedRegister.value = {'id': 'r1', 'name': 'Front'};
      c.emailController.text = 'cal@x.com';
      when(() => posRepo.lastPinLoginUnreachable).thenReturn(true);
      when(
        () => posRepo.pinLogin(
          storeId: any(named: 'storeId'),
          email: any(named: 'email'),
          pin: any(named: 'pin'),
        ),
      ).thenAnswer(
        (_) async => (
          success: false,
          employee: null,
          activeSession: null,
          employeeToken: null,
          message: 'network',
        ),
      );
    });
    tearDown(() => OfflineApprovalService.shared = OfflineApprovalService());

    Future<void> pump(WidgetTester t) => t.pumpWidget(
      ResponsiveSizer(
        builder: (context, o, s) => GetMaterialApp(
          initialRoute: '/pin',
          getPages: [
            GetPage(
              name: '/pin',
              page: () => const Scaffold(body: SizedBox.shrink()),
            ),
            GetPage(
              name: Routes.posHome,
              page: () => const Scaffold(body: SizedBox.shrink()),
            ),
          ],
        ),
      ),
    );

    Future<void> enter(WidgetTester t, String pin) async {
      for (final d in pin.split('')) {
        c.appendDigit(d);
      }
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets(
      'the employee whose shift this is, with the right PIN: signed in offline, straight to the till, token is an offline proof',
      (t) async {
        await pump(t);
        await AppPreferences.savePosEmployee(
          id: 'e1',
          name: 'Cal',
          role: 'cashier',
        );
        await AppPreferences.savePosSession(
          sessionId: 'sess1',
          registerId: 'r1',
          shiftId: 'sh1',
        );
        await enter(t, '1234');
        await t.pumpAndSettle();
        expect(Get.currentRoute, Routes.posHome);
        expect(
          (await AppPreferences.getPosEmployeeToken())!.startsWith('offlogin.'),
          isTrue,
        );
        expect(await AppPreferences.getPosEmployeeId(), 'e1');
      },
    );

    testWidgets(
      'a wrong PIN, an employee never seen on this till, or someone else\'s shift: stays on the PIN screen, no token',
      (t) async {
        await pump(t);
        await AppPreferences.savePosEmployee(
          id: 'e1',
          name: 'Cal',
          role: 'cashier',
        );
        await AppPreferences.savePosSession(
          sessionId: 'sess1',
          registerId: 'r1',
          shiftId: 'sh1',
        );
        await enter(t, '0000');
        expect(Get.currentRoute, '/pin');
        c.emailController.text = 'stranger@x.com';
        await enter(t, '1234');
        expect(Get.currentRoute, '/pin');
        c.emailController.text =
            'mia@x.com'; // a verifier exists, but the open shift belongs to Cal
        await enter(t, '4321');
        expect(Get.currentRoute, '/pin');
        expect(await AppPreferences.getPosEmployeeToken(), isNull);
        await t.pumpAndSettle(const Duration(seconds: 5));
      },
    );

    testWidgets(
      'the server ANSWERED (a refusal): no offline fallback even with a correct PIN in the verifier',
      (t) async {
        await pump(t);
        await AppPreferences.savePosEmployee(
          id: 'e1',
          name: 'Cal',
          role: 'cashier',
        );
        await AppPreferences.savePosSession(
          sessionId: 'sess1',
          registerId: 'r1',
          shiftId: 'sh1',
        );
        when(() => posRepo.lastPinLoginUnreachable).thenReturn(false);
        await enter(t, '1234');
        expect(Get.currentRoute, '/pin');
        expect(await AppPreferences.getPosEmployeeToken(), isNull);
        await t.pumpAndSettle(const Duration(seconds: 5));
      },
    );
  });
}
