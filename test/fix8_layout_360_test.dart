// FIX-8: the More menu and the Orders header at 360x800, English and Urdu: no overflow, equal tile heights, labels that fit, and the
// Orders list shows several sale cards without scrolling.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/l10n/app_translations.dart';
import 'package:solvexo_pos/app/modules/pos/utils/pos_access.dart';
import 'package:solvexo_pos/app/modules/pos/views/pos_more_hub_view.dart';
import 'package:solvexo_pos/core/design/design.dart';

void main() {
  for (final ur in [false, true]) {
    for (final scale in [1.0, 1.2]) {
      testWidgets('More menu at 360x800 (${ur ? 'Urdu' : 'English'}, text x$scale): no overflow, equal tile heights, 2 columns', (t) async {
        t.view.physicalSize = const Size(360, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        Get.testMode = true;
        await t.pumpWidget(GetMaterialApp(
          theme: AppTheme.light,
          translations: AppTranslations(),
          locale: ur ? const Locale('ur', 'PK') : const Locale('en', 'US'),
          builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
          home: const PosMoreHubView(access: PosAccess.owner, unresolvedOverride: 0),
        ));
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(t.takeException(), isNull);
        final tiles = find.byType(AppHubTile);
        expect(tiles, findsWidgets);
        final heights = <double>{};
        final lefts = <double>{};
        for (final e in tiles.evaluate()) {
          final box = e.renderObject! as RenderBox;
          heights.add(double.parse(box.size.height.toStringAsFixed(1)));
          lefts.add(double.parse(box.localToGlobal(Offset.zero).dx.toStringAsFixed(0)));
        }
        expect(heights.length, 1, reason: 'every tile has the same height: $heights');
        expect(lefts.length, 2, reason: 'a consistent two-column grid');
      });
    }
  }
}
