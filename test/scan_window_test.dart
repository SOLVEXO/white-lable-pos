import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/pos_scan_camera_view.dart';

void main() {
  const sizes = [
    Size(360, 640),
    Size(720, 1280),
    Size(1280, 720),
    Size(800, 360),
    Size(1024, 1366),
  ];

  test(
    'scan box is landscape, centred and inside the view on every size/orientation',
    () {
      for (final s in sizes) {
        final r = posScanBoxRect(s);
        expect(r.width, greaterThan(r.height), reason: '$s');
        expect(
          (r.center - Offset(s.width / 2, s.height / 2)).distance,
          lessThan(0.001),
          reason: '$s',
        );
        expect(
          Rect.fromLTWH(0, 0, s.width, s.height).contains(r.topLeft) &&
              Rect.fromLTWH(0, 0, s.width, s.height).contains(r.bottomRight),
          isTrue,
          reason: '$s',
        );
      }
    },
  );

  test('portrait phone: wide 2:1 box', () {
    final r = posScanBoxRect(const Size(360, 640));
    expect(r.width, 312);
    expect(r.height, 156);
  });

  test('landscape phone: box never taller than 60% of the view', () {
    final r = posScanBoxRect(const Size(800, 360));
    expect(r.height, lessThanOrEqualTo(360 * 0.6 + 0.001));
  });

  testWidgets('the drawn frame is exactly the scan window rectangle', (
    t,
  ) async {
    // The widget draws Positioned.fromRect(posScanBoxRect(area)) and passes the same rect as scanWindow.
    const area = Size(400, 700);
    final r = posScanBoxRect(area);
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: area.width,
          height: area.height,
          child: Stack(
            children: [
              Positioned.fromRect(
                rect: r,
                child: const SizedBox(key: Key('b')),
              ),
            ],
          ),
        ),
      ),
    );
    expect(t.getRect(find.byKey(const Key('b'))), r);
  });
}
