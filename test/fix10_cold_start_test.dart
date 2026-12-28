import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/middleware/auth_middleware.dart';
import 'package:solvexo_pos/app/modules/splash_screen/controllers/splash_screen_controller.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// FIX-10 / N9: no employee session survives a cold start or an app kill. Only a PIN entered in THIS run unlocks the till.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> signedInEmployee() async {
    SharedPreferences.setMockInitialValues({});
    await AppPreferences.setTokens(
      accessToken: 'device-token',
      refreshToken: 'r',
    );
    await AppPreferences.setUserRole('seller');
    await AppPreferences.savePosEmployee(
      id: 'e1',
      name: 'Cal',
      role: 'manager',
    );
    await AppPreferences.setPosEmployeeEmail('cal@example.com');
    await AppPreferences.savePosSession(
      sessionId: 's1',
      registerId: 'r1',
      shiftId: 'sh1',
    );
    await AppPreferences.setPosEmployeeToken(
      'employee-jwt',
    ); // what a PIN login does
  }

  test(
    'a PIN login in this run unlocks the till and keeps the employee token',
    () async {
      await signedInEmployee();
      expect(AppPreferences.cachedPinUnlocked, isTrue);
      expect(await AppPreferences.getPosEmployeeToken(), 'employee-jwt');
    },
  );

  test(
    'cold start / app kill: warmCache leaves the till locked and drops the old employee token',
    () async {
      await signedInEmployee();
      await AppPreferences.warmCache(); // what main() does on every process start
      expect(AppPreferences.cachedPinUnlocked, isFalse);
      expect(
        await AppPreferences.getPosEmployeeToken(),
        isNull,
        reason: 'nothing may keep acting as the previous employee',
      );
      // the device token and the running register session are still there (the PIN screen resumes that shift) ...
      expect(AppPreferences.cachedHasPosSession, isTrue);
      expect(AppPreferences.cachedToken, 'device-token');
    },
  );

  test(
    'cold start: every route resolves to the PIN screen until a PIN is entered',
    () async {
      await signedInEmployee();
      await AppPreferences.warmCache();
      expect(
        SplashScreenController.deviceStartRoute(
          pinUnlocked: AppPreferences.cachedPinUnlocked,
          hasPosSession: AppPreferences.cachedHasPosSession,
        ),
        Routes.posPinLogin,
      );
      expect(
        PosAccessMiddleware.redirectFor(
          token: AppPreferences.cachedToken,
          role: AppPreferences.cachedRole,
          pinUnlocked: AppPreferences.cachedPinUnlocked,
          hasPosSession: AppPreferences.cachedHasPosSession,
          requireActiveSession: true,
          restricted: false,
          allowWhenRestricted: false,
        ),
        Routes.posPinLogin,
      );
    },
  );

  test(
    'app kill and relaunch twice in a row never restores a session either',
    () async {
      await signedInEmployee();
      await AppPreferences.warmCache();
      await AppPreferences.warmCache();
      expect(AppPreferences.cachedPinUnlocked, isFalse);
      expect(await AppPreferences.getPosEmployeeToken(), isNull);
    },
  );
}
