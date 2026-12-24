// FIX-8: the Orders header is compact — one Return / Exchange action — so 4+ sale cards fit at 360x800, in English and Urdu.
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
import 'package:solvexo_pos/app/modules/pos_orders/widgets/pos_transaction_card.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/app/modules/pos_orders/views/pos_orders_view.dart';

class _Repo extends Mock implements PosRepository {}

PosSaleModel _s(String id) => PosSaleModel.fromJson({
  '_id': id, 'saleNumber': 'POS-$id', 'storeId': 'store-1', 'sessionId': 's1', 'registerId': 'r', 'employeeId': 'e', 'status': 'completed', 'subtotal': 500.0, 'total': 500.0,
  'paymentMethod': 'cash', 'customerName': 'W', 'createdAt': '2026-12-23T10:00:00.000Z', 'items': [],
});

void main() {
  for (final ur in [false, true]) {
    testWidgets('Orders at 360x800 (${ur ? 'Urdu' : 'English'}): one compact Return / Exchange action, no overflow, 4+ sale cards on the first screen', (t) async {
      Get.testMode = true;
      Get.reset();
      SharedPreferences.setMockInitialValues({'store_id': 'store-1', 'pos_session_id': 's1'});
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final repo = _Repo();
      when(() => repo.getPosSettings(any())).thenAnswer((_) async => null);
      when(() => repo.getSales(storeId: any(named: 'storeId'), sessionId: any(named: 'sessionId'), employeeId: any(named: 'employeeId'), registerId: any(named: 'registerId'), page: any(named: 'page'), from: any(named: 'from'), to: any(named: 'to'), paymentMethod: any(named: 'paymentMethod'), status: any(named: 'status')))
          .thenAnswer((_) async => (items: [for (var k = 0; k < 6; k++) _s('a$k')], hasMore: false, total: 6, totalPages: 1));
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
        locale: ur ? const Locale('ur', 'PK') : const Locale('en', 'US'),
        home: Scaffold(body: PosOrdersView()),
      ));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await t.pump(const Duration(milliseconds: 400));
      expect(t.takeException(), isNull);
      expect(find.byKey(const Key('returnExchangeButton')), findsOneWidget);
      expect(find.byKey(const Key('startExchange')), findsNothing, reason: 'the entries live in the sheet, not in the header');
      final cards = find.byType(PosTransactionCard);
      expect(cards, findsWidgets);
      var onScreen = 0;
      for (final e in cards.evaluate()) {
        final box = e.renderObject! as RenderBox;
        final y = box.localToGlobal(Offset.zero).dy;
        if (y >= 0 && y + box.size.height <= 800) onScreen++;
      }
      expect(onScreen, greaterThanOrEqualTo(4), reason: 'compact header + cards: at least 4 sale cards fit without scrolling');
    });
  }
}
