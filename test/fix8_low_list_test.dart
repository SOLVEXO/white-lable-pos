// FIX-8: the Low list from the 2026-12-24 device test.
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/services/online_gate.dart';
import 'package:solvexo_pos/app/l10n/app_locale.dart';
import 'package:solvexo_pos/utils/money.dart';

void main() {
  test('B11: paper and screen use ONE store-currency format — Rs on the receipt too; a currency with a non-ASCII symbol keeps its ISO code', () {
    expect(Money.formatAscii(500, currency: 'PKR', exponent: 2), 'Rs500.00');
    expect(Money.formatAscii(1234.5, currency: 'USD', exponent: 2), r'$1,234.50');
    expect(Money.formatAscii(1234, currency: 'JPY', exponent: 0), 'JPY 1,234');
    expect(Money.formatAscii(500, currency: 'PKR', exponent: 2), Money.format(500, currency: 'PKR', exponent: 2));
  });

  test('B10: the offline message agrees with a plural subject ("Gift cards: this needs …")', () {
    final m = OnlineRequiredException('Gift cards').message;
    expect(m, startsWith('Gift cards: this needs an internet connection'));
    expect(m, isNot(contains('cards needs')));
  });

  test('B15: leaving Urdu switches the Urdu digits off and saves that', () async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    final p = await AppLocalePreference().init();
    await p.setLanguage(AppLanguage.ur);
    await p.setEasternDigits(true);
    await p.setLanguage(AppLanguage.en);
    expect(p.easternDigits.value, isFalse);
    expect((await AppLocalePreference().init()).easternDigits.value, isFalse);
  });
}
