// B4 — Home after an unlock / reconnect: "Couldn't load your numbers" retries by itself once things are ready (no manual Try again).
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_report_model.dart';
import 'package:solvexo_pos/app/modules/pos/controllers/pos_home_tab_controller.dart';
import 'package:solvexo_pos/app/modules/pos/utils/pos_access.dart';

import 'support/sale_harness.dart' show MockPosRepository;

void main() {
  setUp(() {
    Get.testMode = true;
    SharedPreferences.setMockInitialValues({'store_id': 's1', 'pos_session_id': 'sess1'});
  });
  tearDown(Get.reset);

  test('a failed first load retries on its own and recovers when the session answers', () async {
    final repo = MockPosRepository();
    var calls = 0;
    when(() => repo.getSessionReport(any())).thenAnswer((_) async {
      calls++;
      return calls < 3 ? null : PosSessionReportModel.fromJson(const {});
    });
    when(() => repo.getDashboard(any())).thenAnswer((_) async => null);
    final c = PosHomeTabController(posRepository: repo, accessOverride: PosAccess.cashier, retryDelays: const [Duration(milliseconds: 30), Duration(milliseconds: 30), Duration(milliseconds: 30)]);
    Get.put(c);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(c.failed.value || calls >= 2, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(calls, greaterThanOrEqualTo(3));
    expect(c.failed.value, isFalse, reason: 'recovered without anyone pressing Try again');
  });

  test('gives up after the last delay (no endless polling)', () async {
    final repo = MockPosRepository();
    var calls = 0;
    when(() => repo.getSessionReport(any())).thenAnswer((_) async {
      calls++;
      return null;
    });
    when(() => repo.getDashboard(any())).thenAnswer((_) async => null);
    Get.put(PosHomeTabController(posRepository: repo, accessOverride: PosAccess.cashier, retryDelays: const [Duration(milliseconds: 20), Duration(milliseconds: 20)]));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(calls, 3); // first + 2 retries
  });
}
