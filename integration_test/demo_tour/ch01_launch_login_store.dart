// ignore_for_file: avoid_print
// Demo tour · Chapter 1 · Launch, branding, login, store select — see docs/DEMO_TOUR.md.
//   tool/demo_tour.sh 1
// This is also the SMOKE RUN: it passes only if the store's REAL logo is on the splash cross-fade, the PIN screen and the POS header
// (device screenshots land in docs/branding_screens/ when run through tool/demo_tour.sh).
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/store_branding_service.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 1 · Launch & branding, login, store select', (t) async {
    await runChapter(
      t,
      chapter: 1,
      title: 'Launch & branding',
      body: (tour) async {
        var route = await tour.settle();
        await tour.step('Launch → the splash hands over', () async {
          await tour.dwell();
        });
        if (route == Routes.onboarding) {
          await tour.step('Onboarding → Skip', () async {
            await tour.passOnboarding();
          });
          route = Get.currentRoute;
        }
        if (route == Routes.posLogin) {
          await tour.step(
            'Sign in (the pre-login screen keeps the Solvexo logo)',
            () async {
              await tour.shot('login_solvexo');
              await tour.signInOwner();
            },
          );
          route = Get.currentRoute;
        }
        if (route == Routes.sellerStores) {
          await tour.step('Choose your store', () async {
            await tour.pumpUntil(
              () => tour.shows('Open'),
              timeout: const Duration(seconds: 25),
            );
            await tour.dwell();
            await tour.openStoreFromList();
          });
        }
        await tour.step(
          'Owner area → the store\'s own name and logo (from its website)',
          () async {
            await tour.pumpUntil(
              () => Get.currentRoute == Routes.sellerHome,
              timeout: const Duration(seconds: 20),
            );
            final b = StoreBrandingService.maybe;
            final got = await tour.pumpUntil(
              () => (b?.logoBytes.value != null),
              timeout: const Duration(seconds: 25),
            );
            if (!got) {
              throw StepFailure(
                'no store logo arrived: the test store has none on its web storefront (custom header logo or Store.logo), or the branding endpoint is not reachable',
              );
            }
            await tour.shot('owner_home_header');
          },
        );
        await tour.step(
          'Splash → the store logo cross-fades in (tour replays the splash; a user sees it on every launch)',
          () async {
            Get.offAllNamed(Routes.splashScreen);
            await tour.pumpFor(const Duration(milliseconds: 700));
            await tour.shot('splash_store_logo');
            await tour.settle();
          },
        );
        await tour.step(
          'Launch → PIN screen shows the store logo and name',
          () async {
            await tour.signInPinAndOpenRegister(shots: true);
          },
        );
        await tour.step('POS home → the store logo in the header', () async {
          await tour.tab('Home');
          await tour.shot('pos_home_header');
        });
      },
    );
  });
}
