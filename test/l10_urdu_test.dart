import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/l10n/app_locale.dart';
import 'package:solvexo_pos/app/l10n/app_translations.dart';
import 'package:solvexo_pos/app/printing/raster/doc_raster.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';

void main() {
  test('digits: Western by default, Urdu digits on request, other characters untouched', () {
    expect(localDigits('Rs 1,250.50', eastern: false), 'Rs 1,250.50');
    expect(toEasternDigits('Rs 1,250.50 #07'), 'Rs ۱,۲۵۰.۵۰ #۰۷');
  });

  test('preference: default English, saves Urdu + digit switch, reloads them', () async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    final p = await AppLocalePreference().init();
    expect(p.language.value, AppLanguage.en);
    await p.setLanguage(AppLanguage.ur);
    await p.setEasternDigits(true);
    final again = await AppLocalePreference().init();
    expect(again.language.value, AppLanguage.ur);
    expect(again.easternDigits.value, true);
    expect(AppLanguage.ur.isRtl, true);
    expect(AppLanguage.en.isRtl, false);
  });

  test('every Urdu string is non-empty and English stays the key', () {
    expect(AppTranslations.urdu.values.every((v) => v.trim().isNotEmpty), true);
    final t = AppTranslations().keys;
    expect(t['en_US'], isEmpty);
    expect(t['ur_PK']!['Total'], 'کل');
  });

  test('Urdu receipt labels replace the English words; default stays English', () {
    final d = ReceiptData(receiptNumber: 'R-1', dateText: 'today', cashier: 'Ali', customer: null, subtotal: '100', total: '100', lines: const [], payments: const []);
    final en = DocRaster.receipt(d, paperMm: 80).map((l) => l.text).join('|');
    final ur = DocRaster.receipt(d, paperMm: 80, labels: ReceiptLabels.urdu).map((l) => l.text).join('|');
    expect(en, contains('TOTAL'));
    expect(en, contains('Cashier: Ali'));
    expect(ur, contains('کل'));
    expect(ur, contains('کیشیئر: Ali'));
    expect(ur, contains('شکریہ'));
    expect(ur, isNot(contains('TOTAL')));
  });
}
