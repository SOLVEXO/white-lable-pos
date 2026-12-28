// FIX-10 — N7 (both receipt numbers), the offline receipt in the store's currency format, the Insights "why no reorder" note, Urdu dates and
// counts, and the gift-card "Paid by" method on the wire.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/insights/insights_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/data/services/price_freshness.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/l10n/app_locale.dart';
import 'package:solvexo_pos/app/l10n/app_translations.dart';
import 'package:solvexo_pos/app/modules/pos_reports/views/insights_view.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';

import 'support/sale_harness.dart';

PosSaleModel sale({
  String number = 'POS-00045',
  String? provisional,
  String? offlineRef,
}) => PosSaleModel.fromJson({
  '_id': 's1',
  'saleNumber': number,
  'storeId': 'st',
  'sessionId': 'se',
  'registerId': 'r',
  'employeeId': 'e',
  'status': 'completed',
  'currency': 'PKR',
  'currencyExponent': 2,
  'subtotal': 500.0,
  'discount': 0,
  'tax': 0,
  'total': 500.0,
  'paymentMethod': 'cash',
  'customerName': 'Walk-in',
  'createdAt': '2026-11-12T10:00:00.000Z',
  if (provisional != null) 'provisionalNumber': provisional,
  if (offlineRef != null)
    'invoice': {
      'number': 'INV-1',
      'issuedAt': '2026-11-12T10:00:00.000Z',
      'offlineRef': offlineRef,
    },
  'items': [
    {
      '_id': 'i1',
      'productId': 'p1',
      'variantId': 'v1',
      'name': 'Tea',
      'sku': 'TEA',
      'qty': 1,
      'price': 500.0,
      'lineTotal': 500.0,
      'netMinor': 50000,
      'taxMinor': 0,
    },
  ],
  'payments': [
    {'method': 'cash', 'amount': 500.0},
  ],
});

void main() {
  SaleHarness.setUpAllShared();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('N7 · the number the customer holds next to the server number', () {
    test(
      'the till number is shown beside POS-00045; nothing extra when there is none or it is the same',
      () {
        expect(sale(provisional: 'ATWY-000039').customerNumber, 'ATWY-000039');
        expect(sale(offlineRef: 'OFF-ABC-0007').customerNumber, 'OFF-ABC-0007');
        expect(sale().customerNumber, isNull);
        expect(sale(provisional: 'POS-00045').customerNumber, isNull);
      },
    );
  });

  group('receipt · the store currency format, never the ISO code', () {
    test('an offline sale receipt reads Rs500.00, not PKR 500.00', () {
      final d = ReceiptData.forOfflineSale(
        provisionalNumber: 'ATWY-000039',
        madeAt: DateTime(2026, 12, 24, 16, 26),
        currency: 'PKR',
        exponent: 2,
        items: const [(name: 'POS Product', qty: 1, unitPrice: 500.0)],
        subtotal: 500,
        discount: 0,
        tax: 0,
        total: 500,
        payments: const [(method: 'cash', amount: 500.0, reference: null)],
        change: 0,
      );
      expect(d.total, 'Rs500.00');
      expect(d.total, isNot(contains('PKR')));
      expect(d.subtotal, 'Rs500.00');
    });
  });

  group('Insights · why there are no reorder suggestions', () {
    Future<void> mount(WidgetTester t, MockPosRepository repo) async {
      t.view.physicalSize = const Size(600, 3200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      addTearDown(Get.reset);
      await t.pumpWidget(
        GetMaterialApp(
          theme: AppTheme.light,
          home: InsightsView(repository: repo, storeId: 's1'),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets(
      'data without suggestions explains the rule (reorder point or N days of cover); with suggestions the note is gone',
      (t) async {
        final repo = MockPosRepository();
        when(() => repo.getInsightsEmail('s1')).thenAnswer((_) async => null);
        when(() => repo.insights('s1')).thenAnswer(
          (_) async => Insights.fromJson({
            'days': 30,
            'bestSellers': [
              {'variantId': 'v1', 'name': 'Rice', 'qty': 40},
            ],
            'reorder': [],
            'slowMovers': [],
            'deadStock': [],
            'marginAlerts': [],
            'reorderInfo': {
              'leadDays': 7,
              'coverDays': 41,
              'considered': 3,
              'withReorderPoint': 0,
              'selling': 1,
            },
          }),
        );
        await mount(t, repo);
        expect(find.byKey(const Key('noReorderWhy')), findsOneWidget);
        expect(find.textContaining('7 days'), findsWidgets);
        for (var i = 0; i < 12; i++) {
          await t.pump(const Duration(seconds: 1));
        }
      },
    );

    testWidgets('with a suggestion the note is gone', (t) async {
      final repo = MockPosRepository();
      when(() => repo.getInsightsEmail('s1')).thenAnswer((_) async => null);

      when(() => repo.insights('s1')).thenAnswer(
        (_) async => Insights.fromJson({
          'days': 30,
          'bestSellers': [],
          'slowMovers': [],
          'deadStock': [],
          'marginAlerts': [],
          'reorder': [
            {
              'variantId': 'v1',
              'productId': 'p1',
              'name': 'Rice',
              'stock': 2,
              'suggestedQty': 30,
              'daysOfCover': 1.5,
            },
          ],
        }),
      );
      await mount(t, repo);
      expect(find.byKey(const Key('noReorderWhy')), findsNothing);
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(seconds: 1));
      }
    });
  });

  group('Urdu · dates, times and counts', () {
    tearDown(Get.reset);

    test(
      'English keeps the pattern and Western digits; Urdu turns AM/PM, months and weekdays into Urdu words',
      () {
        expect(localDate('4:26 PM', language: AppLanguage.en), '4:26 PM');
        expect(
          localDate(
            'Mon, 28 Dec 2026 4:26 PM',
            language: AppLanguage.ur,
            eastern: false,
          ),
          'پیر, 28 دسمبر 2026 4:26 شام',
        );
        expect(
          localDate('9:05 AM', language: AppLanguage.ur, eastern: false),
          '9:05 صبح',
        );
        expect(
          localDate('Today', language: AppLanguage.ur, eastern: false),
          'Today',
        ); // only date words are touched
      },
    );

    test(
      'hour counts and price age use Urdu words, with the number as a Western digit',
      () {
        Get.testMode = true;
        Get.put(AppLocalePreference()).language.value = AppLanguage.ur;
        Get.addTranslations(AppTranslations().keys);
        Get.locale = AppLanguage.ur.locale;
        expect(PriceFreshness.hoursLabel(24), isNot('1 day'));
        expect(PriceFreshness.hoursLabel(48), isNot('2 days'));
        expect(PriceFreshness.hoursLabel(6), isNot('6 hours'));
        expect(PriceFreshness.hoursLabel(48), contains('2'));
      },
    );
  });

  group('N8 · gift card sold for card/other money is not drawer cash', () {
    late SaleHarness h;
    setUp(() {
      ServerCapabilities.releaseTwo.value = true;
      ServerCapabilities.features
        ..clear()
        ..add('giftCards');
      h = SaleHarness()..putController();
      h.c.storeId.value = 'store-1';
    });
    tearDown(() {
      ServerCapabilities.features.clear();
      Get.reset();
    });

    test(
      'the chosen method travels to the server; the default stays cash',
      () async {
        when(
          () => h.repo.giftCardSell(
            'store-1',
            amount: any(named: 'amount'),
            code: any(named: 'code'),
            requestId: any(named: 'requestId'),
            sessionId: any(named: 'sessionId'),
            method: any(named: 'method'),
          ),
        ).thenAnswer(
          (_) async => (
            success: true,
            connectivityError: false,
            retryable: false,
            code: null,
            message: null,
            data: <String, dynamic>{'code': 'GC-1'},
          ),
        );
        expect(
          (await h.c.giftCardWrite(
            amount: 50,
            topUp: false,
            requestId: 'r1',
            method: 'card',
          )).error,
          isNull,
        );
        expect(
          (await h.c.giftCardWrite(
            amount: 50,
            topUp: false,
            requestId: 'r2',
          )).error,
          isNull,
        );
        final methods = verify(
          () => h.repo.giftCardSell(
            'store-1',
            amount: any(named: 'amount'),
            code: any(named: 'code'),
            requestId: any(named: 'requestId'),
            sessionId: any(named: 'sessionId'),
            method: captureAny(named: 'method'),
          ),
        ).captured;
        expect(methods, ['card', 'cash']);
      },
    );
  });
}
