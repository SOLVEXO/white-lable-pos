// FIX round (1) — restaurant mode on/off and basic setup in the app, owner only.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant_service.dart';
import 'package:solvexo_pos/app/data/services/owner_session.dart';
import 'package:solvexo_pos/app/modules/restaurant/restaurant_setup_view.dart';
import 'package:solvexo_pos/core/design/design.dart';

import 'support/sale_harness.dart';

void main() {
  SaleHarness.setUpAllShared();
  setUp(() => SharedPreferences.setMockInitialValues({'store_id': 'store-1'}));

  test('the restaurant setup and the e-mail opt-in are owner routes (a device token is refused there)', () {
    expect(OwnerRoutes.requiresOwner('PUT', '/api/pos/store/restaurant/s1'), isTrue);
    expect(OwnerRoutes.requiresOwner('GET', '/api/pos/store/restaurant/s1'), isTrue);
    expect(OwnerRoutes.requiresOwner('PUT', '/api/pos/insights/s1/email'), isTrue);
    expect(OwnerRoutes.requiresOwner('GET', '/api/pos/insights/s1'), isFalse);
  });

  Future<MockPosRepository> mount(WidgetTester t, {required bool owner}) async {
    t.view.physicalSize = const Size(700, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final repo = MockPosRepository();
    when(() => repo.getRestaurantSetup(any())).thenAnswer((_) async => RestaurantSetup.off);
    when(() => repo.putRestaurantSetup(any(), any())).thenAnswer((_) async => (success: true, message: null));
    final svc = RestaurantService(repository: repo, storeId: () async => 'store-1', profiles: () async => []);
    await t.pumpWidget(GetMaterialApp(theme: AppTheme.light, home: RestaurantSetupView(repository: repo, service: svc, isOwner: () async => owner, categories: () => {'c1': 'Mains', 'c2': 'Drinks'}, printers: () async => [])));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    return repo;
  }

  testWidgets('the owner switches it on, adds a floor, tables, a station with categories and courses, and saves', (t) async {
    final repo = await mount(t, owner: true);
    await t.tap(find.byKey(const Key('restaurantEnable')));
    await t.tap(find.byKey(const Key('addFloor')));
    await t.pump();
    await t.tap(find.byKey(const Key('addTable0')));
    await t.tap(find.byKey(const Key('addTable0')));
    await t.pump();
    await t.tap(find.byKey(const Key('seatsPlus0_0')));
    await t.tap(find.byKey(const Key('addStation')));
    await t.pump();
    await t.tap(find.byKey(const Key('stationCat0_c2')));
    await t.enterText(find.byKey(const Key('courses')), 'Starter, Main');
    await t.tap(find.byKey(const Key('saveRestaurant')));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    final body = verify(() => repo.putRestaurantSetup('store-1', captureAny())).captured.single as Map<String, dynamic>;
    expect(body['enabled'], true);
    expect(((body['floors'] as List).single as Map)['tables'], hasLength(2));
    expect((((body['floors'] as List).single as Map)['tables'] as List).first['seats'], 5);
    expect(((body['stations'] as List).single as Map)['categoryIds'], ['c2']);
    expect(body['courses'], ['Starter', 'Main']);
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });

  testWidgets('switching it on with no tables is refused locally; a non-owner sees it read-only with the unlock button', (t) async {
    final repo = await mount(t, owner: true);
    await t.tap(find.byKey(const Key('restaurantEnable')));
    await t.tap(find.byKey(const Key('saveRestaurant')));
    await t.pump();
    verifyNever(() => repo.putRestaurantSetup(any(), any()));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    Get.reset();
    OwnerSession.end();
    final repo2 = await mount(t, owner: false);
    expect(find.byKey(const Key('restaurantReadOnly')), findsOneWidget);
    await t.tap(find.byKey(const Key('saveRestaurant')), warnIfMissed: false);
    verifyNever(() => repo2.putRestaurantSetup(any(), any()));
  });
}
