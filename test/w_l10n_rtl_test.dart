// L10 — the sale screen in Urdu: right-to-left, Urdu words on screen, no layout overflow at phone and tablet widths, Urdu digits when chosen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/l10n/app_locale.dart';
import 'package:solvexo_pos/app/l10n/app_translations.dart';
import 'package:solvexo_pos/utils/money.dart';

import 'support/sale_harness.dart';

void main() {
  SaleHarness.setUpAllShared();

  for (final size in const [Size(390, 844), Size(1024, 768)]) {
    testWidgets('sale screen in Urdu at ${size.width.toInt()}px: RTL, translated, no overflow', (t) async {
      SharedPreferences.setMockInitialValues({});
      final h = SaleHarness();
      await h.mount(t, size: size, locale: AppLanguage.ur.locale, translations: AppTranslations());
      h.addLine(h.products.first);
      await h.settle(t);
      expect(t.takeException(), isNull);
      final ctx = t.element(find.byType(Scaffold).first);
      expect(Directionality.of(ctx), TextDirection.rtl);
      expect(Get.locale?.languageCode, 'ur');
      // at least one translated word is on screen
      expect(find.textContaining(RegExp(r'[\u0600-\u06FF]')), findsWidgets);
    });
  }

  testWidgets('on-screen amounts use Urdu digits only when the switch is on', (t) async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    final pref = Get.put(AppLocalePreference());
    expect(Money.format(1250.5, currency: 'PKR', exponent: 2), contains('1,250.50'));
    pref.language.value = AppLanguage.ur;
    pref.easternDigits.value = true;
    expect(Money.format(1250.5, currency: 'PKR', exponent: 2), contains('۱,۲۵۰.۵۰'));
    Get.reset();
  });
}
