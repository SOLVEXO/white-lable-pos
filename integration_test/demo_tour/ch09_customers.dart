// ignore_for_file: avoid_print
// Demo tour · Chapter 9 · Customers  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 9      (or: flutter test integration_test/demo_tour/ch09_customers.dart -d <device> --dart-define=… )
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 9 · Customers', (t) async {
    await runChapter(
      t,
      chapter: 9,
      title: 'Customers',
      body: (tour) async {
        await tour.reachPosHome();
        await tour.visit('More → Customers (directory)', [
          'Customers',
        ], start: 'More');
        await tour.visit(
          'Customers → a customer profile',
          ['Customers'],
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
      },
    );
  });
}
