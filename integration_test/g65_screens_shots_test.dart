// G6.5 — real simulator screenshots of the sign-in screen and every outcome message it can show (the REAL PosLoginView; the
// repository is a stub, so each message is the app's own wording). Theme: --dart-define=SHOT_THEME=dark (default light). Run:
//   SIM_DEVICE_ID=<udid> tool/shoot.sh integration_test/g65_screens_shots_test.dart docs/pos-blueprint/g6_5_screenshots/light phone
// ignore_for_file: avoid_print
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response, FormData, MultipartFile;
import 'package:integration_test/integration_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:solvexo_pos/app/data/repositories/auth_repository.dart';
import 'package:solvexo_pos/app/data/services/social_auth_service.dart';
import 'package:solvexo_pos/app/modules/pos_login/controllers/pos_login_controller.dart';
import 'package:solvexo_pos/app/modules/pos_login/views/pos_login_view.dart';
import 'package:solvexo_pos/app/modules/seller_stores/controllers/seller_stores_controller.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/sound_util.dart';

class _Auth extends Mock implements AuthRepository {}

class _Social extends Mock implements SocialAuthService {}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const dark = String.fromEnvironment('SHOT_THEME') == 'dark';

  Future<void> settle(WidgetTester t, [int ms = 1200]) async {
    for (var i = 0; i < ms ~/ 100; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('sign-in screen and its outcome messages', (t) async {
    SoundUtil.enabled = false;
    final c = Get.put(PosLoginController(authRepository: _Auth(), socialAuth: _Social()));
    c.isCheckingSession.value = false;
    await t.pumpWidget(GetMaterialApp(theme: dark ? AppTheme.dark : AppTheme.light, home: const PosLoginView()));
    await settle(t);

    final cases = <String, String?>{
      'signin_default': null,
      'signin_no_account': SignInFailure.noAccountMessage,
      'signin_no_store': SellerStoresController.noStoreMessage,
      'signin_wrong_password': 'Wrong email or password. Check them and try again.',
      'signin_suspended': 'This account has been suspended. Please contact support.',
      'signin_no_access': SellerStoresController.noAccessMessage,
      'signin_offline': 'No internet connection. Check your network and try again.',
    };
    for (final e in cases.entries) {
      c.notice.value = e.value;
      await settle(t);
      print('SHOT ${e.key}');
      await settle(t, 2500);
    }
  });
}
