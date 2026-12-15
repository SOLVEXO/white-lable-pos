// ignore_for_file: avoid_print
// Demo tour · Chapter 3 · PIN login, register, POS home  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 3      (or: flutter test integration_test/demo_tour/ch03_pin_register_home.dart -d <device> --dart-define=… )
import 'package:flutter_test/flutter_test.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 3 · PIN login, register, POS home', (t) async {
    await runChapter(
      t,
      chapter: 3,
      title: 'PIN login, register, POS home',
      body: (tour) async {
        await tour.reachPosHome();
        await tour.step('POS home → today at a glance', () async {
          await tour.tab('Home');
          await tour.shot('pos_home_header');
          await tour.browse();
        });
        await tour.step('POS home → this shift (register card)', () async {
          await tour.tab('Home');
          await tour.dwell();
        });
      },
    );
  });
}
