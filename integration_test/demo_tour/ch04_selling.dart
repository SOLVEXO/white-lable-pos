// ignore_for_file: avoid_print
// Demo tour · Chapter 4 · Selling  — see docs/DEMO_TOUR.md. Run alone:
//   tool/demo_tour.sh 4      (or: flutter test integration_test/demo_tour/ch04_selling.dart -d <device> --dart-define=… )
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'tour.dart';

void main() {
  Tour.bind();
  testWidgets('Chapter 4 · Selling', (t) async {
    await runChapter(
      t,
      chapter: 4,
      title: 'Selling',
      body: (tour) async {
        await tour.reachPosHome();
        // search / scan, cart, modifiers, discount, hold, held sales, cash checkout, sale detail, receipt, tax invoice
        await tour.step('Sell → search a product', () async {
          await tour.tab('Sell');
          await tour.dwell();
          final search = find.byType(TextField);
          if (search.evaluate().isNotEmpty)
            await t.enterText(search.first, 'a');
          await tour.pumpFor(const Duration(milliseconds: 800));
        });
        await tour.step('Sell → add a product to the cart', () async {
          // the first product tile in the grid (a test product)
          final tiles = find.byType(InkWell);
          if (tiles.evaluate().isEmpty)
            throw StepFailure('no product tiles on the Sell screen');
          await t.tap(
            tiles.at(tiles.evaluate().length > 6 ? 6 : 0),
            warnIfMissed: false,
          );
          await tour.pumpFor(const Duration(seconds: 1));
          // a modifier / variant sheet may open: show it, then add
          if (tour.shows('Add to sale')) {
            await tour.dwell();
            await tour.tapText('Add to sale');
          } else if (tour.shows('Select variant')) {
            await tour.dwell();
            await tour.back();
          }
        });
        await tour.optional(
          'Sell → scan with the camera (needs camera permission)',
          () async {
            await tour.tapTooltip('Scan');
            await tour.dwell();
            await tour.back();
          },
        );
        await tour.step('Sell → cart', () async {
          if (tour.shows('Cart,')) {
            await tour.tapText('Cart,');
          }
          await tour.dwell();
        });
        await tour.step('Sell → discount (opened, then closed)', () async {
          await tour.tapText('Discount');
          await tour.dwell();
          await tour.back();
        });
        await tour.step('Sell → hold the sale', () async {
          await tour.tapText('Hold', last: true);
          await tour.dwell();
          if (tour.shows('Hold sale')) {
            await tour.tapText('Hold sale');
          }
          await tour.pumpFor(const Duration(seconds: 1));
        });
        await tour.visit('More → Held sales (the parked sale)', [
          'Held sales',
        ], browseIt: false);
        await tour.step(
          'Sell → cash checkout (split-tender screen shown)',
          () async {
            await tour.tab('Sell');
            // the held sale was resumed or the cart is empty: add the same kind of product again
            final tiles = find.byType(InkWell);
            if (tiles.evaluate().isNotEmpty)
              await t.tap(
                tiles.at(tiles.evaluate().length > 6 ? 6 : 0),
                warnIfMissed: false,
              );
            await tour.pumpFor(const Duration(seconds: 1));
            if (tour.shows('Add to sale')) {
              await tour.tapText('Add to sale');
            }
            await tour.tapText('Charge');
            await tour.dwell();
            if (tour.shows('Split payment')) {
              await tour.tapText('Split payment');
              await tour.dwell();
              await tour.back();
            }
            await tour.tapText(
              'Exact',
            ); // exact cash, no change: nothing real changes hands
            await tour.dwell();
            await tour.tapText('Charge', last: true);
            await tour.pumpFor(const Duration(seconds: 3));
          },
        );
        await tour.step('Sale done → receipt', () async {
          await tour.dwell();
          await tour.shot('sale_receipt');
          if (tour.shows('New sale')) {
            await tour.tapText('New sale');
          }
        });
        await tour.step(
          'Orders → sale detail → receipt preview, tax invoice',
          () async {
            await tour.tab('Orders');
            await tour.dwell();
            final rows = find.byType(ListTile);
            if (rows.evaluate().isEmpty)
              throw StepFailure('no sales in Orders');
            await t.tap(rows.first, warnIfMissed: false);
            await tour.pumpFor(const Duration(seconds: 2));
            await tour.browse();
            if (tour.shows('Tax invoice')) {
              await tour.tapText('Tax invoice');
              await tour.dwell();
              await tour.back();
            }
          },
          recover: () => tour.backTo(Routes.posHome),
        );
        await tour.visit('Settings → receipt designer (opened, not changed)', [
          'Store settings',
          'Receipt designer',
        ]);
      },
    );
  });
}
