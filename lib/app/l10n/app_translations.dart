import 'package:get/get.dart';
import 'package:solvexo_pos/app/l10n/ur_part1.dart';
import 'package:solvexo_pos/app/l10n/ur_part2.dart';
import 'package:solvexo_pos/app/l10n/ur_part3.dart';
import 'package:solvexo_pos/app/l10n/ur_part4.dart';
import 'package:solvexo_pos/app/l10n/ur_part5.dart';
import 'package:solvexo_pos/app/l10n/ur_part6.dart';

/// L10 — Urdu strings for the till's core words, via GetX `.tr` (English text is the key, so English needs no table and a missing Urdu
/// entry simply shows English). Grows screen by screen: wrap a label in `'Total'.tr` and add its Urdu here.
class AppTranslations extends Translations {
  @override
  Map<String, Map<String, String>> get keys => {'en_US': const {}, 'ur_PK': urdu};

  static const Map<String, String> urdu = {
    ...urduPart1, ...urduPart2, ...urduPart3, ...urduPart4, ...urduPart5, ...urduPart6,
    'Sell': 'فروخت', 'Pay': 'ادائیگی', 'Cash': 'نقد', 'Card': 'کارڈ', 'Total': 'کل', 'Subtotal': 'ذیلی کل', 'Discount': 'رعایت', 'Tax': 'ٹیکس',
    'Change': 'بقایا', 'Cancel': 'منسوخ', 'Done': 'مکمل', 'Save': 'محفوظ کریں', 'Search': 'تلاش', 'Customer': 'گاہک', 'Cashier': 'کیشیئر',
    'Receipt': 'رسید', 'Print receipt': 'رسید پرنٹ کریں', 'New sale': 'نئی فروخت', 'Refund': 'واپسی', 'Exchange': 'تبادلہ', 'Orders': 'آرڈرز',
    'Products': 'مصنوعات', 'Settings': 'ترتیبات', 'Language': 'زبان', 'Appearance': 'ظاہری شکل', 'Offline': 'آف لائن', 'Online': 'آن لائن',
    'Add to cart': 'ٹوکری میں ڈالیں', 'Remove': 'ہٹائیں', 'Quantity': 'مقدار', 'Price': 'قیمت', 'Gift card': 'گفٹ کارڈ', 'Balance': 'بیلنس',
    'Open shift': 'شفٹ شروع کریں', 'Close shift': 'شفٹ بند کریں', 'Expected cash': 'متوقع نقد', 'Sign out': 'سائن آؤٹ', 'Yes': 'جی ہاں', 'No': 'نہیں',
    'Thank you!': 'شکریہ!', 'Barcode': 'بارکوڈ', 'Stock': 'اسٹاک', 'Low stock': 'کم اسٹاک', 'Out of stock': 'اسٹاک ختم', 'Back': 'واپس',
  };
}

/// Words printed on a receipt, per language. English is the default and what every existing receipt uses.
class ReceiptLabels {
  const ReceiptLabels({
    this.receipt = 'Receipt', this.cashier = 'Cashier', this.subtotal = 'Subtotal', this.discount = 'Discount', this.tax = 'Tax', this.total = 'TOTAL',
    this.change = 'Change', this.customer = 'Customer', this.pointsEarned = 'Points earned', this.pointsRedeemed = 'Points redeemed',
    this.pointsBalance = 'Points balance', this.thanks = '',
  });
  final String receipt, cashier, subtotal, discount, tax, total, change, customer, pointsEarned, pointsRedeemed, pointsBalance, thanks;

  static const english = ReceiptLabels();
  static const urdu = ReceiptLabels(
    receipt: 'رسید', cashier: 'کیشیئر', subtotal: 'ذیلی کل', discount: 'رعایت', tax: 'ٹیکس', total: 'کل', change: 'بقایا', customer: 'گاہک',
    pointsEarned: 'حاصل پوائنٹس', pointsRedeemed: 'استعمال شدہ پوائنٹس', pointsBalance: 'پوائنٹس بیلنس', thanks: 'شکریہ! دوبارہ تشریف لائیں',
  );
}
