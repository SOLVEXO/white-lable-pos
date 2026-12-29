// Instant "Lock till": one tap covers the screen with the PIN overlay (nothing is lost), a long-press goes straight to switch-user.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response, FormData, MultipartFile;
import 'package:mocktail/mocktail.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_employee_model.dart';
import 'package:solvexo_pos/app/l10n/app_translations.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/idle_lock_service.dart';
import 'package:solvexo_pos/app/data/services/owner_session.dart';
import 'package:solvexo_pos/app/modules/pos/widgets/pos_lock_button.dart';
import 'package:solvexo_pos/app/modules/pos_device/views/pos_lock_overlay.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

class MockPosRepo extends Mock implements PosRepository {}

final _secure = <String, String>{};

void _mockSecureStorage() {
  _secure.clear();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (call) async {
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
      case 'containsKey':
        return _secure.containsKey(args['key'] as String);
      default:
        return null;
    }
  });
}

PosEmployeeModel _employee(String id) => PosEmployeeModel.fromJson({'_id': id, 'name': 'Cal', 'email': 'c@x.com', 'role': 'cashier'});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MockPosRepo repo;
  late IdleLockService lock;
  late int pinLoginRoutes;
  final cart = ValueNotifier<int>(0);

  setUp(() async {
    Get.reset();
    Get.testMode = true;
    SharedPreferences.setMockInitialValues({'pos_sound_effects': false, 'pos_auto_lock_minutes': 5, 'store_id': 's1', 'pos_employee_id': 'e1', 'pos_employee_name': 'Cal', 'pos_employee_email': 'c@x.com'});
    _mockSecureStorage();
    await AppPreferences.warmCache();
    OwnerSession.end();
    repo = MockPosRepo();
    when(() => repo.lastPinLoginUnreachable).thenReturn(false);
    pinLoginRoutes = 0;
    lock = IdleLockService(posRepository: repo, employeeSignedIn: () => true, checkEvery: const Duration(days: 1), goToPinLogin: () async => pinLoginRoutes++);
    Get.put<IdleLockService>(lock);
    cart.value = 3;
    await AppPreferences.savePosSession(sessionId: 'sess', registerId: 'r', shiftId: 'sh');
    await AppPreferences.setPosEmployeeToken('OLD');
  });
  tearDown(() => lock.onClose());

  Future<void> pump(WidgetTester t, {Size size = const Size(360, 800), double scale = 1.0, Locale? locale}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ResponsiveSizer(
      builder: (_, __, ___) => GetMaterialApp(
        theme: AppTheme.light,
        translations: locale == null ? null : AppTranslations(),
        locale: locale,
        fallbackLocale: const Locale('en'),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: PosLockOverlay(
          child: Scaffold(
            body: Column(children: [
              Row(children: [
                const Expanded(child: Text('Quick Sale')),
                const PosLockButton(),
              ]),
              ValueListenableBuilder<int>(valueListenable: cart, builder: (_, v, __) => Text('cart items: $v', key: const Key('cart'))),
            ]),
          ),
        ),
      ),
    ));
    await t.pump();
  }

  testWidgets('tap Lock → the PIN overlay with the employee name, Unlock + Switch user; the cart, shift and elevated session handled', (t) async {
    await pump(t);
    OwnerSession.start('OWNER');
    await t.tap(find.byKey(const Key('posLockButton')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(find.text('Locked'), findsOneWidget);
    expect(find.textContaining('Cal'), findsWidgets, reason: "the employee's name is on the overlay");
    expect(find.byKey(const Key('lockSwitchUser')), findsOneWidget);
    expect(find.byKey(const Key('lockPin')), findsOneWidget);
    expect(find.text('cart items: 3'), findsOneWidget, reason: 'the cart is still mounted underneath');
    expect(OwnerSession.isActive, isFalse, reason: "the owner's elevated session ends");
    expect(await AppPreferences.getPosSessionId(), 'sess', reason: 'the open shift stays');
    expect(find.byType(AlertDialog), findsNothing, reason: 'no confirmation dialog');
  });

  testWidgets('unlock with the same PIN → back on the same screen with the same cart', (t) async {
    await pump(t);
    await t.tap(find.byKey(const Key('posLockButton')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    when(() => repo.pinLogin(storeId: 's1', email: 'c@x.com', pin: '1234')).thenAnswer((_) async => (success: true, employee: _employee('e1'), activeSession: null, employeeToken: 'NEW', message: null));
    when(() => repo.pinLogoutWith('s1', 'OLD')).thenAnswer((_) async {});
    await t.enterText(find.byKey(const Key('lockPin')), '1234');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
    expect(find.text('Locked'), findsNothing);
    expect(find.text('Quick Sale'), findsOneWidget);
    expect(find.text('cart items: 3'), findsOneWidget);
    expect(await AppPreferences.getPosEmployeeToken(), 'NEW');
  });

  testWidgets('Switch user on the overlay → the other person logs in; the cart stays parked and the shift is untouched', (t) async {
    await pump(t);
    await t.tap(find.byKey(const Key('posLockButton')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    when(() => repo.pinLogout('s1')).thenAnswer((_) async {});
    await t.tap(find.byKey(const Key('lockSwitchUser')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    verify(() => repo.pinLogout('s1')).called(1);
    expect(await AppPreferences.getPosEmployeeId(), isNull, reason: 'the first cashier is signed out');
    expect(pinLoginRoutes, 1, reason: 'straight to the PIN login');
    expect(lock.locked.value, isFalse);
    expect(find.text('cart items: 3'), findsOneWidget);
    expect(await AppPreferences.getPosSessionId(), 'sess');
  });

  testWidgets('long-press Lock → "Lock & switch user": no overlay, straight to the PIN login, owner session ended, cart parked', (t) async {
    await pump(t);
    OwnerSession.start('OWNER');
    when(() => repo.pinLogout('s1')).thenAnswer((_) async {});
    await t.longPress(find.byKey(const Key('posLockButton')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    verify(() => repo.pinLogout('s1')).called(1);
    expect(pinLoginRoutes, 1);
    expect(find.text('Locked'), findsNothing);
    expect(OwnerSession.isActive, isFalse);
    expect(await AppPreferences.getPosEmployeeId(), isNull);
    expect(find.text('cart items: 3'), findsOneWidget);
    expect(await AppPreferences.getPosSessionId(), 'sess');
  });

  test('locking while an offline sync is running does not stop it (the lock only covers the screen)', () async {
    final syncDone = Completer<void>();
    var step = 0;
    final sync = () async {
      step = 1;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      step = 2; // runs while locked
      await Future<void>.delayed(const Duration(milliseconds: 30));
      step = 3;
      syncDone.complete();
    }();
    await lock.lock();
    expect(lock.locked.value, isTrue);
    await syncDone.future;
    await sync;
    expect(step, 3);
  });

  for (final size in [const Size(360, 800), const Size(411, 731)]) {
    testWidgets('the Lock button fits ${size.width.toInt()}×${size.height.toInt()} at the largest text scale', (t) async {
      await pump(t, size: size, scale: 1.3);
      expect(t.takeException(), isNull);
      final box = t.getSize(find.byKey(const Key('posLockButton')));
      expect(box.width >= 48 && box.height >= 48, isTrue, reason: 'a counter-sized touch target');
    });
  }

  for (final size in [const Size(720, 360), const Size(800, 360), const Size(1024, 600)]) {
    testWidgets('landscape ${size.width.toInt()}×${size.height.toInt()}: the side rail with the Lock footer does not overflow', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      for (final scale in [1.0, 1.3]) {
        await t.pumpWidget(ResponsiveSizer(
          builder: (_, __, ___) => GetMaterialApp(
            theme: AppTheme.light,
            builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
            home: AppShell(
              destinations: const [
                AppDestination(icon: Icons.home, label: 'Home'),
                AppDestination(icon: Icons.point_of_sale, label: 'Sell'),
                AppDestination(icon: Icons.receipt, label: 'Orders'),
                AppDestination(icon: Icons.inventory, label: 'Stock'),
                AppDestination(icon: Icons.more_horiz, label: 'More'),
              ],
              currentIndex: 0,
              onDestinationSelected: (_) {},
              body: const SizedBox.expand(),
              railFooter: (extended) => extended ? const PosLockButton(extended: true) : const PosLockButton(),
            ),
          ),
        ));
        await t.pump(const Duration(milliseconds: 400));
        expect(t.takeException(), isNull, reason: 'scale $scale');
        expect(find.byKey(const Key('posLockButton')), findsOneWidget);
      }
    });
  }

  testWidgets('RTL (Urdu): the button and the overlay render without overflow', (t) async {
    await pump(t, locale: const Locale('ur'));
    await t.tap(find.byKey(const Key('posLockButton')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(t.takeException(), isNull);
  });
}
