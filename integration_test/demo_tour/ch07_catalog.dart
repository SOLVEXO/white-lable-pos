// ignore_for_file: avoid_print
// Demo tour · Chapter 7 · Catalog  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 7      (or: flutter test integration_test/demo_tour/ch07_catalog.dart -d <device> --dart-define=… )
import 'package:flutter_test/flutter_test.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 7 · Catalog', (t) async {
    await runChapter(
      t,
      chapter: 7,
      title: 'Catalog',
      body: (tour) async {
        await tour.reachPosHome();
        await tour.visit('More → Catalog', ['Catalog'], start: 'More');
        await tour.visit('More → Products & pricing', [
          'Products & pricing',
        ], start: 'More');
        await tour.visit(
          'Products & pricing → New product (form opened, then cancelled)',
          ['Products & pricing', 'New product'],
          start: 'More',
          extra: () async {
            await tour.back();
          },
        );
        await tour.visit('Products & pricing → Categories', [
          'Products & pricing',
          'Categories',
        ], start: 'More');
        await tour.visit('Products & pricing → Modifier groups', [
          'Products & pricing',
          'Modifier groups',
        ], start: 'More');
        await tour.visit('Products & pricing → Price books', [
          'Products & pricing',
          'Price books',
        ], start: 'More');
        await tour.visit('Products & pricing → Import from CSV (opened only)', [
          'Products & pricing',
          'Import from CSV',
        ], start: 'More');
      },
    );
  });
}
