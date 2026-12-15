// ignore_for_file: avoid_print
// Demo tour · Chapter 13 · Reports  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 13      (or: flutter test integration_test/demo_tour/ch13_reports.dart -d <device> --dart-define=… )
import 'package:flutter_test/flutter_test.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 13 · Reports', (t) async {
    await runChapter(
      t,
      chapter: 13,
      title: 'Reports',
      body: (tour) async {
        await tour.reachPosHome();
        await tour.visit('More → Business pulse', [
          'Business pulse',
        ], start: 'More');
        await tour.visit('More → Reports', ['Reports'], start: 'More');
        await tour.visit('Reports → Sales', [
          'Reports',
          'Sales',
        ], start: 'More');
        await tour.visit('Reports → Profit', [
          'Reports',
          'Profit',
        ], start: 'More');
        await tour.visit('Reports → Payment mix', [
          'Reports',
          'Payment mix',
        ], start: 'More');
        await tour.visit('More → Date-range report', [
          'Date-range report',
        ], start: 'More');
        await tour.visit('More → Daily report', [
          'Daily report',
        ], start: 'More');
        await tour.visit('More → Shift summary (session report)', [
          'Shift summary',
        ], start: 'More');
        await tour.visit('More → Shift history', [
          'Shift history',
        ], start: 'More');
        await tour.visit('More → Audit log', ['Audit log'], start: 'More');
      },
    );
  });
}
