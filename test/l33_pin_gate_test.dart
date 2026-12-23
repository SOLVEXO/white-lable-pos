import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/local/online_order_local_store.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/app/data/local/sealed_text.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/modules/pos_online_orders/controllers/online_orders_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/middleware/auth_middleware.dart';
import 'package:solvexo_pos/app/modules/pos_online_orders/views/online_orders_view.dart';
import 'package:solvexo_pos/app/modules/splash_screen/controllers/splash_screen_controller.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

String? _r({
  bool pin = false,
  bool session = true,
  bool active = true,
  bool restricted = false,
  bool allowRestricted = false,
  String? token = 't',
  String? role = 'seller',
}) => PosAccessMiddleware.redirectFor(
  token: token,
  role: role,
  pinUnlocked: pin,
  hasPosSession: session,
  requireActiveSession: active,
  restricted: restricted,
  allowWhenRestricted: allowRestricted,
);

void main() {
  group('cold start: a device token / open register alone never opens the till', () {
    test(
      'splash: a registered till goes to the PIN screen unless a PIN was given in this run',
      () {
        expect(
          SplashScreenController.deviceStartRoute(
            pinUnlocked: false,
            hasPosSession: true,
          ),
          Routes.posPinLogin,
        );
        expect(
          SplashScreenController.deviceStartRoute(
            pinUnlocked: false,
            hasPosSession: false,
          ),
          Routes.posPinLogin,
        );
        expect(
          SplashScreenController.deviceStartRoute(
            pinUnlocked: true,
            hasPosSession: true,
          ),
          Routes.posHome,
        );
      },
    );

    test(
      'guarded screens: an open register session without a PIN in this run is sent to the PIN screen (also in restricted mode)',
      () {
        expect(_r(pin: false, session: true), Routes.posPinLogin);
        expect(
          _r(
            pin: false,
            session: true,
            restricted: true,
            allowRestricted: true,
          ),
          Routes.posPinLogin,
        );
        expect(_r(pin: true, session: true), isNull);
        expect(
          _r(pin: true, session: false),
          Routes.posPinLogin,
        ); // PIN given but no register open yet
        expect(
          _r(
            pin: true,
            session: false,
            restricted: true,
            allowRestricted: true,
          ),
          isNull,
        );
        expect(
          _r(pin: false, active: false),
          isNull,
        ); // PIN screen / open register themselves
        expect(_r(token: null), Routes.posLogin);
        expect(_r(role: 'buyer'), Routes.posLogin);
      },
    );

    test(
      'the PIN flag lives in memory only: set by a PIN sign-in, cleared by sign-out',
      () async {
        AppPreferences.debugSetPinUnlocked(false);
        expect(AppPreferences.cachedPinUnlocked, isFalse);
        await AppPreferences.setPosEmployeeToken('x').catchError((_) {});
        expect(AppPreferences.cachedPinUnlocked, isTrue);
        await AppPreferences.clearPosEmployee().catchError((_) {});
        expect(AppPreferences.cachedPinUnlocked, isFalse);
      },
    );
  });

  group('online orders without a PIN session', () {
    late Directory tmp;
    late OnlineOrderLocalStore store;
    late _MockRepo repo;
    late OnlineOrderSyncService sync;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      Get.testMode = true;
      Get.reset();
      tmp = await Directory.systemTemp.createTemp('l33_');
      store = OnlineOrderLocalStore(
        dbPath: '${tmp.path}/o.db',
        sealed: SealedText(
          cipher: AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 5))),
        ),
      );
      repo = _MockRepo();
      ServerCapabilities.releaseTwo.value = true;
      ServerCapabilities.features.assignAll({'onlineOrders'});
      AppPreferences.debugSetCachedToken('device-token');
      AppPreferences.debugSetPinUnlocked(false);
      sync = OnlineOrderSyncService(
        repository: repo,
        store: store,
        storeId: () async => 'st1',
      );
      Get.put<OnlineOrderSyncService>(sync);
    });

    tearDown(() async {
      Get.reset();
      await store.close();
      await tmp.delete(recursive: true);
      AppPreferences.debugSetCachedToken(null);
      AppPreferences.debugSetPinUnlocked(false);
      ServerCapabilities.releaseTwo.value = null;
      ServerCapabilities.features.clear();
    });

    test(
      'background sync makes NO call to the PIN-tier route until a PIN session exists, then runs once',
      () async {
        when(
          () => repo.onlineOrdersDelta(any(), cursor: any(named: 'cursor')),
        ).thenAnswer((_) async => null);
        sync.start(every: const Duration(hours: 1));
        addTearDown(sync.onClose);
        expect(await sync.sync(), isFalse);
        expect(await sync.sync(), isFalse);
        verifyNever(
          () => repo.onlineOrdersDelta(any(), cursor: any(named: 'cursor')),
        );
        AppPreferences.debugSetPinUnlocked(true); // someone signs in with a PIN
        for (var i = 0; i < 60; i++) {
          try {
            verify(
              () => repo.onlineOrdersDelta(any(), cursor: any(named: 'cursor')),
            ).called(greaterThanOrEqualTo(1));
            break;
          } catch (_) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        }
      },
    );

    testWidgets(
      'the empty list says "Enter your PIN to see online orders" with a button to the PIN screen — not "Not synced yet"',
      (t) async {
        var pinScreen = false;
        final ctl = Get.put(
          OnlineOrdersController(
            sync: sync,
            repository: repo,
            storeId: () async => 'st1',
          ),
        );
        await t.runAsync(ctl.load);
        await t.pumpWidget(
          GetMaterialApp(
            home: Scaffold(body: OnlineOrdersView(controller: ctl)),
            getPages: [
              GetPage(
                name: Routes.posPinLogin,
                page: () {
                  pinScreen = true;
                  return const Scaffold(body: Text('PIN SCREEN'));
                },
              ),
            ],
          ),
        );
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await t.pump(const Duration(milliseconds: 400));
        expect(
          find.text('Enter your PIN to see online orders'),
          findsOneWidget,
        );
        expect(find.text('Not synced yet'), findsNothing);
        expect(find.text('No online orders here'), findsNothing);
        await t.tap(find.text('Enter PIN'));
        await t.pumpAndSettle();
        expect(pinScreen, isTrue);
      },
    );

    testWidgets('with a PIN session the normal empty state shows', (t) async {
      AppPreferences.debugSetPinUnlocked(true);
      final ctl = Get.put(
        OnlineOrdersController(
          sync: sync,
          repository: repo,
          storeId: () async => 'st1',
        ),
      );
      await t.runAsync(ctl.load);
      await t.pumpWidget(
        GetMaterialApp(
          home: Scaffold(body: OnlineOrdersView(controller: ctl)),
        ),
      );
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('No online orders here'), findsOneWidget);
      expect(find.text('Enter your PIN to see online orders'), findsNothing);
    });
  });
}

class _MockRepo extends Mock implements PosRepository {}
