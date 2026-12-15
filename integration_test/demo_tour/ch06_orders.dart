// ignore_for_file: avoid_print
// Demo tour · Chapter 6 · Orders and day orders  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 6      (or: flutter test integration_test/demo_tour/ch06_orders.dart -d <device> --dart-define=… )
import 'package:flutter_test/flutter_test.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 6 · Orders and day orders', (t) async {
    await runChapter(
      t,
      chapter: 6,
      title: 'Orders and day orders',
      body: (tour) async {
        await tour.reachPosHome();
        await tour.step('Orders (tab)', () async {
          await tour.tab('Orders');
          await tour.dwell();
          await tour.browse();
        });
        await tour.visit(
          'Reports → Day orders',
          ['Reports', 'Sales'],
          extra: () async {
            if (tour.shows('Day orders')) {
              await tour.tapText('Day orders');
            }
          },
          optionalStep: true,
        );
      },
    );
  });
}
