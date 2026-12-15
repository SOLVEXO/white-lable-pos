// ignore_for_file: avoid_print
// Demo tour · Chapter 8 · Inventory  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 8      (or: flutter test integration_test/demo_tour/ch08_inventory.dart -d <device> --dart-define=… )
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 8 · Inventory', (t) async {
    await runChapter(
      t,
      chapter: 8,
      title: 'Inventory',
      body: (tour) async {
        await tour.reachPosHome();
        await tour.visit('Inventory → overview', ['Inventory'], start: 'More');
        await tour.visit('Inventory → Stock list', [
          'Inventory',
          'Stock list',
        ], start: 'More');
        await tour.visit(
          'Inventory → an item (detail)',
          ['Inventory', 'Stock list'],
          start: 'More',
          extra: () async {
            final rows = find.byType(ListTile);
            if (rows.evaluate().isNotEmpty) {
              await t.tap(rows.first, warnIfMissed: false);
              await tour.pumpFor(const Duration(seconds: 2));
              await tour.browse(pages: 1);
            }
          },
        );
        await tour.visit('Inventory → Movement history', [
          'Inventory',
          'Movement history',
        ], start: 'More');
        await tour.visit('Inventory → Stock count (opened, not started)', [
          'Inventory',
          'Stock count',
        ], start: 'More');
        await tour.visit('Inventory → Approval limits', [
          'Inventory',
          'Approval limits',
        ], start: 'More');
        await tour.visit('More → Sync & needs attention', [
          'Sync & needs attention',
        ], start: 'More');
        await tour.visit('Inventory → Transfers', [
          'Inventory',
          'Transfers',
        ], start: 'More');
        await tour.visit('Inventory → Expiring lots', [
          'Inventory',
          'Expiring lots',
        ], start: 'More');
        await tour.visit('Stock tab → Stock activity', [
          'Stock activity',
        ], start: 'Stock');
      },
    );
  });
}
