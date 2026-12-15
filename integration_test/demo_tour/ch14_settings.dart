// ignore_for_file: avoid_print
// Demo tour · Chapter 14 · Settings  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 14      (or: flutter test integration_test/demo_tour/ch14_settings.dart -d <device> --dart-define=… )
import 'package:flutter_test/flutter_test.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 14 · Settings', (t) async {
    await runChapter(
      t,
      chapter: 14,
      title: 'Settings',
      body: (tour) async {
        await tour.reachPosHome();
        await tour.visit(
          'Store settings → Payments setup (opened only; Raast stays on the mock provider)',
          ['Store settings', 'Payments setup'],
          start: 'More',
        );
        await tour.visit('Store settings → Integrations', [
          'Store settings',
          'Integrations',
        ], start: 'More');
        await tour.visit('Store settings → Business verification (KYB)', [
          'Store settings',
          'Business verification',
        ], start: 'More');
        await tour.visit('More → Store tax profile', [
          'Store tax profile',
        ], start: 'More');
        await tour.visit('Store settings → Store time zone', [
          'Store settings',
          'Store time zone',
        ], start: 'More');
        await tour.visit('Store settings → Notifications (alerts)', [
          'Store settings',
          'Notifications',
        ], start: 'More');
        await tour.visit('Store settings → Security', [
          'Store settings',
          'Security',
        ], start: 'More');
        await tour.visit('Store settings → Backup & sync', [
          'Store settings',
          'Backup & sync',
        ], start: 'More');
        await tour.visit('More → Offline mode', [
          'Offline mode',
        ], start: 'More');
        await tour.visit('More → Plan status', ['Plan status'], start: 'More');
        await tour.visit('Store settings → Receipt designer', [
          'Store settings',
          'Receipt designer',
        ], start: 'More');
        await tour.visit('Store settings → Printer, Help, About', [
          'Store settings',
          'Help',
        ], start: 'More');
        await tour.visit('More → Settings (device)', [
          'Settings',
        ], start: 'More');
      },
    );
  });
}
