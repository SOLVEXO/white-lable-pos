// ignore_for_file: avoid_print
// Demo tour · Chapter 11 · Cash  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 11      (or: flutter test integration_test/demo_tour/ch11_cash.dart -d <device> --dart-define=… )
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 11 · Cash', (t) async {
    await runChapter(
      t,
      chapter: 11,
      title: 'Cash',
      body: (tour) async {
        await tour.reachPosHome();
        await tour.visit('More → Cash & expenses', [
          'Cash & expenses',
        ], start: 'More');
        await tour.visit('Cash → Expenses', [
          'Cash & expenses',
          'Expenses',
        ], start: 'More');
        await tour.visit(
          'Expenses → one expense',
          ['Cash & expenses', 'Expenses'],
          start: 'More',
          extra: () async {
            final rows = find.byType(ListTile);
            if (rows.evaluate().isNotEmpty) {
              await t.tap(rows.first, warnIfMissed: false);
              await tour.pumpFor(const Duration(seconds: 2));
            }
          },
        );
        await tour.visit('Cash → Daybook', [
          'Cash & expenses',
          'Daybook',
        ], start: 'More');
      },
    );
  });
}
