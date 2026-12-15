// ignore_for_file: avoid_print
// Demo tour · Chapter 15 · Close register, end shift, lock  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 15      (or: flutter test integration_test/demo_tour/ch15_close_lock.dart -d <device> --dart-define=… )
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 15 · Close register, end shift, lock', (t) async {
    await runChapter(
      t,
      chapter: 15,
      title: 'Close register, end shift, lock',
      body: (tour) async {
        await tour.reachPosHome();
        await tour.step('Home → Shift summary', () async {
          await tour.tab('Home');
          await tour.dwell();
          if (tour.shows('Shift summary')) {
            await tour.tapText('Shift summary');
          }
        }, recover: () => tour.backTo(Routes.posHome));
        await tour.backTo(Routes.posHome);
        await tour.step(
          'Home → Close shift (counted cash, confirmed: the test shift ends)',
          () async {
            await tour.tab('Home');
            await tour.tapText('Close shift');
            await tour.dwell();
            // the close form: cash counted = expected (the form pre-fills; nothing is invented)
            if (tour.shows('Close Shift'))
              await tour.tapText('Close Shift', last: true);
            await tour.pumpFor(const Duration(seconds: 3));
          },
          recover: () => tour.backTo(Routes.posHome),
        );
        await tour.optional('Lock the till (idle lock screen)', () async {
          await tour.dwell();
          if (tour.shows('Locked')) {
            await tour.dwell();
          }
        });
      },
    );
  });
}
