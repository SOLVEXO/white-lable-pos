// ignore_for_file: avoid_print
// Demo tour · Chapter 12 · Team  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 12      (or: flutter test integration_test/demo_tour/ch12_team.dart -d <device> --dart-define=… )
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 12 · Team', (t) async {
    await runChapter(
      t,
      chapter: 12,
      title: 'Team',
      body: (tour) async {
        await tour.reachPosHome();
        await tour.visit('More → Clock in', ['Clock in'], start: 'More');
        await tour.visit('Team → Attendance', ['Attendance'], start: 'More');
        await tour.visit(
          'Attendance → one record',
          ['Attendance'],
          start: 'More',
          extra: () async {
            final rows = find.byType(ListTile);
            if (rows.evaluate().isNotEmpty) {
              await t.tap(rows.first, warnIfMissed: false);
              await tour.pumpFor(const Duration(seconds: 2));
            }
          },
        );
        await tour.visit('Team → Roster', ['Roster'], start: 'More');
        await tour.visit('Team → Attendance report', [
          'Attendance report',
        ], start: 'More');
        await tour.visit('Team → Roles & permissions', [
          'Roles & permissions',
        ], start: 'More');
        await tour.visit('App → Permissions', ['Permissions'], start: 'More');
      },
    );
  });
}
