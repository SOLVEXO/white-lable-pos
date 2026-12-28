// B5 — the Orders header must not be cut off at 720 px (and 1280 px) wide: no overflow, search + action + filter chips all reachable.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/l10n/app_translations.dart';
import 'package:solvexo_pos/app/modules/pos_orders/controllers/pos_orders_controller.dart';
import 'package:solvexo_pos/app/modules/pos_orders/views/pos_orders_view.dart';
import 'package:solvexo_pos/core/design/design.dart';

class _Repo extends Mock implements PosRepository {}

PosSaleModel _s(String id) => PosSaleModel.fromJson({
      '_id': id,
      'saleNumber': 'POS-$id',
      'storeId': 'store-1',
      'sessionId': 's1',
      'registerId': 'r',
      'employeeId': 'e',
      'status': 'completed',
      'subtotal': 500.0,
      'total': 500.0,
      'paymentMethod': 'cash',
      'customerName': 'W',
      'createdAt': '2026-12-23T10:00:00.000Z',
      'items': [],
    });

void main() {
  for (final size in const [Size(720, 1280), Size(1280, 800), Size(720, 1604)]) {
    for (final scale in const [1.0, 1.3]) {
      testWidgets('Orders header at ${size.width.toInt()}x${size.height.toInt()}, text x$scale: nothing cut off', (t) async {
        Get.testMode = true;
        Get.reset();
        SharedPreferences.setMockInitialValues({'store_id': 'store-1', 'pos_session_id': 's1'});
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1.0;
        addTearDown(t.view.reset);
        final repo = _Repo();
        when(() => repo.getPosSettings(any())).thenAnswer((_) async => null);
        when(() => repo.getSales(storeId: any(named: 'storeId'), sessionId: any(named: 'sessionId'), employeeId: any(named: 'employeeId'), registerId: any(named: 'registerId'), page: any(named: 'page'), from: any(named: 'from'), to: any(named: 'to'), paymentMethod: any(named: 'paymentMethod'), status: any(named: 'status')))
            .thenAnswer((_) async => (items: [for (var k = 0; k < 4; k++) _s('a$k')], hasMore: false, total: 4, totalPages: 1));
        ServerCapabilities.releaseTwo.value = true;
        ServerCapabilities.features.assignAll({'exchanges'});
        addTearDown(() {
          ServerCapabilities.releaseTwo.value = null;
          ServerCapabilities.features.clear();
          Get.reset();
        });
        Get.put(PosOrdersController(posRepository: repo));
        await t.pumpWidget(GetMaterialApp(
          theme: AppTheme.light,
          translations: AppTranslations(),
          locale: const Locale('en', 'US'),
          builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
          home: Scaffold(body: PosOrdersView()),
        ));
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
        await t.pump(const Duration(milliseconds: 400));
        expect(t.takeException(), isNull, reason: 'no RenderFlex overflow');
        for (final k in const ['ordersSearch', 'returnExchangeButton']) {
          final r = t.getRect(find.byKey(Key(k)));
          expect(r.left, greaterThanOrEqualTo(0), reason: k);
          expect(r.right, lessThanOrEqualTo(size.width), reason: k);
        }
        // the top bar's title is fully on screen
        final title = t.getRect(find.text('Transactions'));
        expect(title.left, greaterThanOrEqualTo(0));
        expect(title.right, lessThanOrEqualTo(size.width));
      });
    }
  }
}
