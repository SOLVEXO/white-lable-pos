// FIX-10: at 360x800, English and Urdu — the offline pill never sits on the "Quick Sale" title, and the cart's "Gift card" chip is fully visible.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/components/network_status_banner.dart';
import 'package:solvexo_pos/app/data/services/network_status_service.dart';
import 'package:solvexo_pos/app/l10n/app_translations.dart';
import 'package:solvexo_pos/app/modules/pos_home/views/pos_home_view.dart';
import 'support/sale_harness.dart';

void main() {
  SaleHarness.setUpAllShared();

  for (final ur in [false, true]) {
    for (final scale in [1.0, 1.2]) {
      final tag = '${ur ? 'Urdu' : 'English'}, text x$scale';

      Future<SaleHarness> mount(WidgetTester t, {bool offline = false}) async {
        final h = SaleHarness();
        if (offline) Get.put<NetworkStatusService>(NetworkStatusService()..isOnline.value = false);
        await h.mount(
          t,
          size: const Size(360, 800),
          locale: ur ? const Locale('ur', 'PK') : const Locale('en', 'US'),
          translations: AppTranslations(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(top: 40, bottom: 0), textScaler: TextScaler.linear(scale)), // a status bar
              child: NetworkStatusBanner(child: PosHomeView()),
            ),
          ),
        );
        return h;
      }

      // (the test font is much wider than the real one, so the pill is only measured at the normal text size)
      // ignore: curly_braces_in_flow_control_structures
      if (scale == 1.0) testWidgets('offline pill does not overlap the Quick Sale title ($tag)', (t) async {
        await mount(t, offline: true);
        final pill = find.byKey(const Key('syncStatusPill'));
        expect(pill, findsOneWidget);
        final title = find.text(ur ? 'فوری فروخت' : 'Quick Sale');
        expect(title, findsOneWidget);
        final a = t.getRect(pill);
        final b = t.getRect(title);
        expect(a.overlaps(b), isFalse, reason: 'pill $a vs title $b');
        expect(t.takeException(), isNull);
      });

      testWidgets('the cart Gift card chip is fully visible ($tag)', (t) async {
        final h = await mount(t);
        h.addLine(product('a', price: 50), qty: 1);
        await h.settle(t);
        await t.tapAt(const Offset(180, 800 - 30)); // the cart pill: expand
        await h.settle(t, frames: 12);
        final chip = find.byKey(const Key('giftCardButton'));
        expect(chip, findsOneWidget);
        final list = find.ancestor(of: chip, matching: find.byType(Scrollable)).first;
        final viewport = t.getRect(list);
        final r = t.getRect(chip);
        expect(r.bottom, lessThanOrEqualTo(viewport.bottom), reason: 'chip $r vs list $viewport');
        expect(r.top, greaterThanOrEqualTo(viewport.top));
        expect(t.takeException(), isNull);
      });
    }
  }
}
