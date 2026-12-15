// ignore_for_file: avoid_print
// Demo tour · Chapter 5 · Returns  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 5      (or: flutter test integration_test/demo_tour/ch05_returns.dart -d <device> --dart-define=… )
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 5 · Returns', (t) async {
    await runChapter(
      t,
      chapter: 5,
      title: 'Returns',
      body: (tour) async {
        await tour.reachPosHome();
        await tour.step(
          'Orders → a sale → Return (opened, then backed out)',
          () async {
            await tour.tab('Orders');
            await tour.dwell();
            final rows = find.byType(ListTile);
            if (rows.evaluate().isEmpty)
              throw StepFailure('no sales in Orders');
            await t.tap(rows.first, warnIfMissed: false);
            await tour.pumpFor(const Duration(seconds: 2));
            await tour.tapText('Return or void');
            await tour.dwell();
            await tour.browse(pages: 1);
            // never confirmed: a return / void moves money
            await tour.back();
            await tour.back();
          },
          recover: () => tour.backTo(Routes.posHome),
        );
      },
    );
  });
}
