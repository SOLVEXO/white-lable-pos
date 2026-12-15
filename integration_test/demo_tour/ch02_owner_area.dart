// ignore_for_file: avoid_print
// Demo tour · Chapter 2 · Owner area — see docs/DEMO_TOUR.md.   tool/demo_tour.sh 2
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 2 · Owner area', (t) async {
    await runChapter(
      t,
      chapter: 2,
      title: 'Owner area',
      body: (tour) async {
        await tour.reachPosHome();
        // The owner gate shows the first time an owner-only row is opened (the owner's password, typed from DEMO_PASSWORD).
        await tour.visit(
          'More → Devices (the owner gate asks for the owner password first)',
          ['Devices'],
        );
        await tour.visit(
          'More → Team & registers (owner area: employees, registers)',
          ['Team & registers'],
        );
        await tour.visit('More → Store settings (the settings hub)', [
          'Store settings',
        ]);
        await tour.optional(
          'Device setup → Register this device (only shown while this phone is not yet registered)',
          () async {
            if (AppPreferences.cachedDeviceMode)
              throw StepFailure(
                'this phone is already registered as a till (shown in chapter 1 on first run)',
              );
            await tour.dwell();
          },
        );
        await tour.visit('Store settings → Registers & devices → Devices', [
          'Store settings',
          'Devices',
        ]);
        await tour.optional(
          'Owner area → Plan status (opened, nothing purchased)',
          () async {
            await tour.backTo(Routes.posHome);
            await tour.tab('More');
            await tour.tapText('Plan status');
            await tour.unlockOwnerIfAsked();
            await tour.dwell();
          },
        );
        await tour.backTo(Routes.posHome);
      },
    );
  });
}
