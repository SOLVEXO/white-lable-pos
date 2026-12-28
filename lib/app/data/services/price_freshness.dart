import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// L1.1: how old the till's copy of the prices may get before the sale screen warns about it (amber). A DEVICE preference (kept across
/// sign-out like the appearance choice); default 24 hours.
class PriceFreshness {
  PriceFreshness._();
  static const prefsKey = 'pos_price_stale_hours';
  static const defaultHours = 24;
  static const choices = [6, 12, 24, 48, 72];

  static final RxInt staleHours = defaultHours.obs;

  static Future<void> load() async {
    try {
      final v = (await SharedPreferences.getInstance()).getInt(prefsKey);
      staleHours.value = (v != null && v >= 1 && v <= 24 * 30) ? v : defaultHours;
    } catch (_) {
      staleHours.value = defaultHours;
    }
  }

  static Future<void> set(int hours) async {
    staleHours.value = hours;
    try {
      await (await SharedPreferences.getInstance()).setInt(prefsKey, hours);
    } catch (_) {}
  }

  /// "Prices updated just now / 3 min ago / 2 h ago / 3 d ago"
  static String ageText(Duration age) {
    if (age.inSeconds < 45) return 'Prices updated just now'.tr;
    if (age.inMinutes < 60) return 'Prices updated @a0 min ago'.trParams({'a0': '${age.inMinutes < 1 ? 1 : age.inMinutes}'});
    if (age.inHours < 48) return 'Prices updated @a0 h ago'.trParams({'a0': '${age.inHours}'});
    return 'Prices updated @a0 d ago'.trParams({'a0': '${age.inDays}'});
  }

  static bool isStale(Duration age, int hours) => age >= Duration(hours: hours);

  static String hoursLabel(int h) => h % 24 == 0 ? (h == 24 ? '@a0 day' : '@a0 days').trParams({'a0': '${h ~/ 24}'}) : '@a0 hours'.trParams({'a0': '$h'});
}
