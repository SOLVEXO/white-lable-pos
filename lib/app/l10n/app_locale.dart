import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// L10 — the device's language and digit style. A DEVICE preference like the appearance choice: saved locally, survives sign-out,
/// applies at once (the app root observes [language]). Default English + Western digits (0-9); Urdu switches the layout to right-to-left.
enum AppLanguage {
  en('English', 'English', Locale('en', 'US')),
  ur('اردو', 'Urdu', Locale('ur', 'PK'));

  const AppLanguage(this.nativeName, this.label, this.locale);
  final String nativeName, label;
  final Locale locale;
  bool get isRtl => this == ur;
  static AppLanguage parse(String? s) => values.firstWhere((l) => l.name == s, orElse: () => en);
}

class AppLocalePreference extends GetxService {
  AppLocalePreference({Future<SharedPreferences> Function()? prefs}) : _prefs = prefs ?? SharedPreferences.getInstance;
  static const languageKey = 'device_language';
  static const easternDigitsKey = 'device_eastern_digits';
  final Future<SharedPreferences> Function() _prefs;

  final Rx<AppLanguage> language = AppLanguage.en.obs;

  /// Urdu/Arabic-Indic digits (۰-۹) instead of 0-9. Off by default; only offered with Urdu.
  final RxBool easternDigits = false.obs;

  Future<AppLocalePreference> init() async {
    try {
      final p = await _prefs();
      language.value = AppLanguage.parse(p.getString(languageKey));
      easternDigits.value = p.getBool(easternDigitsKey) ?? false;
    } catch (_) {}
    _apply();
    return this;
  }

  Future<void> setLanguage(AppLanguage l) async {
    language.value = l;
    // Urdu digits belong to Urdu: leaving it switches them off, so they never survive into English (B15).
    final resetDigits = l != AppLanguage.ur && easternDigits.value;
    if (resetDigits) easternDigits.value = false;
    _apply();
    try {
      final p = await _prefs();
      await p.setString(languageKey, l.name);
      if (resetDigits) await p.setBool(easternDigitsKey, false);
    } catch (_) {}
  }

  Future<void> setEasternDigits(bool v) async {
    easternDigits.value = v;
    try {
      await (await _prefs()).setBool(easternDigitsKey, v);
    } catch (_) {}
  }

  void _apply() {
    _current = language.value;
    if (Get.isRegistered<AppLocalePreference>() || Get.testMode == false) {
      try {
        Get.updateLocale(language.value.locale);
      } catch (_) {}
    }
  }

  static AppLanguage _current = AppLanguage.en;

  /// The language in force (for code with no BuildContext: receipts, labels).
  static AppLanguage get current => Get.isRegistered<AppLocalePreference>() ? Get.find<AppLocalePreference>().language.value : _current;
  static bool get useEasternDigits => Get.isRegistered<AppLocalePreference>() && Get.find<AppLocalePreference>().easternDigits.value && current == AppLanguage.ur;
}

/// 0-9 → ۰-۹ (Urdu digits). Everything else is left as it is.
String toEasternDigits(String s) {
  const west = '0123456789', east = '۰۱۲۳۴۵۶۷۸۹';
  final b = StringBuffer();
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    final i = west.indexOf(c);
    b.write(i < 0 ? c : east[i]);
  }
  return b.toString();
}

/// Digits as the user chose them (Western by default).
String localDigits(String s, {bool? eastern}) => (eastern ?? AppLocalePreference.useEasternDigits) ? toEasternDigits(s) : s;

/// A date / time already formatted by `DateFormat` (English names, "4:26 PM") as the device language wants it: Western digits by default,
/// and in Urdu the month, weekday and AM/PM words in Urdu so the order reads naturally ("4:26 شام", not "PM 4:26"). English is unchanged.
String localDate(String s, {bool? eastern, AppLanguage? language}) {
  var out = s;
  if ((language ?? AppLocalePreference.current) == AppLanguage.ur) {
    const words = <String, String>{
      'January': 'جنوری', 'February': 'فروری', 'March': 'مارچ', 'April': 'اپریل', 'June': 'جون', 'July': 'جولائی', 'August': 'اگست', 'September': 'ستمبر',
      'October': 'اکتوبر', 'November': 'نومبر', 'December': 'دسمبر', 'Jan': 'جنوری', 'Feb': 'فروری', 'Mar': 'مارچ', 'Apr': 'اپریل', 'May': 'مئی',
      'Jun': 'جون', 'Jul': 'جولائی', 'Aug': 'اگست', 'Sep': 'ستمبر', 'Sept': 'ستمبر', 'Oct': 'اکتوبر', 'Nov': 'نومبر', 'Dec': 'دسمبر',
      'Monday': 'پیر', 'Tuesday': 'منگل', 'Wednesday': 'بدھ', 'Thursday': 'جمعرات', 'Friday': 'جمعہ', 'Saturday': 'ہفتہ', 'Sunday': 'اتوار',
      'Mon': 'پیر', 'Tue': 'منگل', 'Wed': 'بدھ', 'Thu': 'جمعرات', 'Fri': 'جمعہ', 'Sat': 'ہفتہ', 'Sun': 'اتوار',
      'AM': 'صبح', 'PM': 'شام',
    };
    out = out.replaceAllMapped(RegExp('\\b(${words.keys.join('|')})\\b'), (m) => words[m.group(1)]!);
  }
  return localDigits(out, eastern: eastern);
}
