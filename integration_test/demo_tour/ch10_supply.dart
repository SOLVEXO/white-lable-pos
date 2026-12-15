// ignore_for_file: avoid_print
// Demo tour · Chapter 10 · Supply  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 10      (or: flutter test integration_test/demo_tour/ch10_supply.dart -d <device> --dart-define=… )
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 10 · Supply', (t) async {
    await runChapter(
      t,
      chapter: 10,
      title: 'Supply',
      body: (tour) async {
        await tour.reachPosHome();
        await tour.visit('More → Suppliers & purchase orders', [
          'Suppliers & purchase orders',
        ], start: 'More');
        await tour.visit('Supply → Suppliers', [
          'Suppliers & purchase orders',
          'Suppliers',
        ], start: 'More');
        await tour.visit(
          'Supply → a supplier',
          ['Suppliers & purchase orders', 'Suppliers'],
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
        await tour.visit('Supply → Purchase orders', [
          'Suppliers & purchase orders',
          'Purchase orders',
        ], start: 'More');
        await tour.visit(
          'Purchase orders → order form (opened, then cancelled)',
          ['Suppliers & purchase orders', 'Purchase orders'],
          start: 'More',
          extra: () async {
            if (tour.shows('New order')) {
              await tour.tapText('New order');
              await tour.dwell();
              await tour.back();
            }
          },
        );
        await tour.visit('Supply → Receive stock (opened only)', [
          'Suppliers & purchase orders',
          'Receive stock',
        ], start: 'More');
        await tour.visit('Supply → Payables', [
          'Suppliers & purchase orders',
          'Payables',
        ], start: 'More');
        await tour.visit(
          'Payables → a supplier ledger',
          ['Suppliers & purchase orders', 'Payables'],
          start: 'More',
          extra: () async {
            final rows = find.byType(ListTile);
            if (rows.evaluate().isNotEmpty) {
              await t.tap(rows.first, warnIfMissed: false);
              await tour.pumpFor(const Duration(seconds: 2));
            }
          },
        );
      },
    );
  });
}
