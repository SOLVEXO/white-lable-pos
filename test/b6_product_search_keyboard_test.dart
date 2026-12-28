// B6 / B-4 — the "Add a product" sheet with the keyboard open (a 720x1604 phone at 2x = 360x802 dp, keyboard ~310 dp) must not overflow.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/modules/pos_supply/controllers/supply_common.dart';
import 'package:solvexo_pos/app/modules/pos_supply/views/product_search_sheet.dart';
import 'package:solvexo_pos/core/design/design.dart';

import 'support/sale_harness.dart' show MockPosRepository;

void main() {
  testWidgets('keyboard up: no overflow, list area still has height', (t) async {
    Get.testMode = true;
    t.view.physicalSize = const Size(720, 1604);
    t.view.devicePixelRatio = 2.0;
    t.view.viewInsets = const FakeViewPadding(bottom: 620); // 310 dp keyboard
    t.view.padding = const FakeViewPadding(top: 56); // 28 dp status bar
    addTearDown(t.view.reset);
    final search = SupplyProductSearch(repository: MockPosRepository(), storeId: () async => 's');
    await t.pumpWidget(GetMaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: Builder(builder: (c) => Center(child: ElevatedButton(onPressed: () => SupplyProductSearchSheet.open(search), child: const Text('open'))))),
    ));
    await t.tap(find.text('open'));
    await t.pump(const Duration(milliseconds: 500));
    expect(t.takeException(), isNull, reason: 'no BOTTOM OVERFLOWED');
    final box = t.getSize(find.byKey(const Key('supplySearchBox')));
    expect(box.height, greaterThanOrEqualTo(96));
    Get.back<void>();
    await t.pumpAndSettle(const Duration(milliseconds: 100));
  });
}
