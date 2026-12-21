import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/network_status_service.dart';
import 'package:solvexo_pos/app/modules/pos_reports/controllers/price_differences_controller.dart';
import 'package:solvexo_pos/app/modules/pos_reports/views/price_differences_view.dart';

class _Repo extends Mock implements PosRepository {}

void main() {
  late _Repo repo;
  setUp(() {
    Get.testMode = true;
    repo = _Repo();
    Get.put<NetworkStatusService>(NetworkStatusService()..isOnline.value = true);
  });
  tearDown(Get.reset);

  Map<String, dynamic> sale(String id, int diff, bool alert) => {
        '_id': id,
        'saleNumber': 'INV-$id',
        'createdAt': '2026-12-01T10:00:00.000Z',
        'employeeName': 'Sara',
        'currency': 'PKR',
        'currencyExponent': 2,
        'priceDifference': {'differenceMinor': diff, 'alert': alert},
      };

  testWidgets('lists differences with sign + alert wording, and the switch asks for alertOnly', (t) async {
    when(() => repo.getPriceDifferences(any(), alertOnly: any(named: 'alertOnly'), page: any(named: 'page'))).thenAnswer((inv) async {
      final only = inv.namedArguments[#alertOnly] as bool;
      return (sales: [if (!only) sale('a', -1500, false), sale('b', 90000, true)], total: only ? 1 : 2);
    });
    final c = Get.put(PriceDifferencesController(repository: repo, storeId: 's1'), tag: 'pd');
    await t.pumpWidget(GetMaterialApp(home: PriceDifferencesView(controller: c)));
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('priceDiff_a')), findsOneWidget);
    expect(find.text('Above the alert limit'), findsOneWidget);
    expect(find.text('Within the limit'), findsOneWidget);
    await c.setAlertOnly(true);
    await t.pump();
    expect(find.byKey(const Key('priceDiff_a')), findsNothing);
    expect(find.byKey(const Key('priceDiff_b')), findsOneWidget);
    verify(() => repo.getPriceDifferences('s1', alertOnly: true, page: any(named: 'page'))).called(1);
  });
}
