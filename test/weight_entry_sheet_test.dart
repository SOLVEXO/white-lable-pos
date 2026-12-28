import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/scale/scale_barcode.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/weight_sheet.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/money.dart';

Widget _host(WeightEntrySheet sheet, {TextDirection dir = TextDirection.ltr}) {
  return GetMaterialApp(
    theme: AppTheme.light,
    home: Directionality(
      textDirection: dir,
      child: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: sheet))),
    ),
  );
}

Future<void> _pump(WidgetTester t, WeightEntrySheet s, {Size size = const Size(360, 800), TextDirection dir = TextDirection.ltr}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(_host(s, dir: dir));
  await t.pump();
}

String _entry(WidgetTester t) => (t.widget(find.byKey(const Key('weightEntry'))) as Text).data!;
String _line(WidgetTester t) => (t.widget(find.byKey(const Key('weightTotal'))) as Text).data!;
bool _addEnabled(WidgetTester t) => t.widget<AppButton>(find.byKey(const Key('weightAdd'))).onPressed != null;

Future<void> _tap(WidgetTester t, String key) async {
  await t.ensureVisible(find.byKey(Key(key)));
  await t.tap(find.byKey(Key(key)));
  await t.pump();
}

void main() {
  setUp(() {
    Money.configure(currency: 'PKR', exponent: 2);
  });

  const price = 200.0;
  WeightEntrySheet sheet({int max = WeightEntrySheet.defaultMaxGrams, List<int> recent = const [], ScaleHardware? scale, int? initial, double? pricePerKg = price}) =>
      WeightEntrySheet(heading: 'Tomatoes', pricePerKg: pricePerKg, maxGrams: max, recentGrams: recent, scale: scale, initialGrams: initial);

  testWidgets('presets: tap sets, a second tap on the same preset adds, long-press adds', (t) async {
    await _pump(t, sheet());
    expect(_addEnabled(t), isFalse);
    await _tap(t, 'wp_500');
    expect(_entry(t), '0.5');
    await _tap(t, 'wp_250'); // another preset replaces
    expect(_entry(t), '0.25');
    await _tap(t, 'wp_250'); // second tap adds
    expect(_entry(t), '0.5');
    await t.longPress(find.byKey(const Key('wp_1000')));
    await t.pump();
    expect(_entry(t), '1.5');
    expect(_addEnabled(t), isTrue);
  });

  testWidgets('steppers move by 1 kg / 100 g / 50 g and never go below 0.001 kg or above the cap', (t) async {
    await _pump(t, sheet(max: 3000));
    await _tap(t, 'ws_g_minus50'); // nothing to remove yet
    expect(_entry(t), '0');
    await _tap(t, 'ws_g_plus50');
    expect(_entry(t), '0.05');
    await _tap(t, 'ws_g_plus100');
    expect(_entry(t), '0.15');
    await _tap(t, 'ws_kg_plus1');
    expect(_entry(t), '1.15');
    await _tap(t, 'ws_kg_minus1');
    await _tap(t, 'ws_kg_minus1'); // would go below zero → clamps to 0.001 kg
    expect(_entry(t), '0.001');
    expect(_addEnabled(t), isTrue);
    for (var i = 0; i < 5; i++) {
      await _tap(t, 'ws_kg_plus1');
    }
    expect(_entry(t), '3');
    expect(find.byKey(const Key('weightLimit')), findsOneWidget);
  });

  testWidgets('keypad + kg/g toggle stay in sync: 750 g ↔ 0.750 kg', (t) async {
    await _pump(t, sheet());
    await _tap(t, 'weightUnit_g');
    for (final k in ['7', '5', '0']) {
      await _tap(t, 'wk_$k');
    }
    expect(_entry(t), '750');
    expect(find.text('= 0.750 kg'), findsOneWidget);
    expect(_line(t), '0.750 kg × ${Money.format(200)}/kg = ${Money.format(150)}');
    await _tap(t, 'weightUnit_kg');
    expect(_entry(t), '0.75');
    expect(find.text('= 750 g'), findsOneWidget);
    // decimals: 3 max in kg
    await _tap(t, 'wk_back'); // 0.7
    await _tap(t, 'wk_back'); // 0.
    await _tap(t, 'wk_back'); // 0
    await _tap(t, 'wk_back'); // ''
    await _tap(t, 'wk_dot');
    for (final k in ['1', '2', '3', '4']) {
      await _tap(t, 'wk_$k');
    }
    expect(_entry(t), '0.123'); // the 4th decimal is refused
  });

  testWidgets('the decimal key is off in grams mode, and a lone leading zero is replaced', (t) async {
    await _pump(t, sheet());
    await _tap(t, 'wk_0');
    await _tap(t, 'wk_5');
    expect(_entry(t), '5');
    await _tap(t, 'weightUnit_g');
    await _tap(t, 'wk_dot');
    expect(_entry(t), '5000'); // 5 kg shown as grams; the dot was ignored
  });

  testWidgets('by amount: Rs → weight rounded to 1 g, with the exact resulting amount', (t) async {
    await _pump(t, sheet(pricePerKg: 300));
    await _tap(t, 'wMode_amount');
    expect(find.byKey(const Key('weightEntryUnit')), findsOneWidget);
    for (final k in ['1', '0', '0']) {
      await _tap(t, 'wk_$k');
    }
    // 100 / 300 per kg = 0.33333 kg → 333 g → exact 99.90
    expect(_line(t), '0.333 kg × ${Money.format(300)}/kg = ${Money.format(99.9)}');
    expect(find.text('0.333 kg · exact ${Money.format(99.9)}'), findsOneWidget);
    await t.tap(find.byKey(const Key('weightAdd')));
    await t.pump();
    // switching back keeps the weight
    await _tap(t, 'wMode_weight');
    expect(_entry(t), '0.333');
  });

  testWidgets('without a price (returns) there is no By-amount mode and no price in the line; capped at the returnable weight', (t) async {
    await _pump(t, sheet(pricePerKg: null, max: 1200));
    expect(find.byKey(const Key('wMode_amount')), findsNothing);
    await _tap(t, 'wp_1000');
    expect(_line(t), '1.000 kg');
    await _tap(t, 'wp_1000'); // would be 2 kg > 1.2 kg → capped at the returnable weight
    expect(_entry(t), '1.2');
    expect(find.byKey(const Key('weightLimit')), findsOneWidget);
    await _tap(t, 'wk_5'); // typing past the cap is refused too
    expect(_entry(t), '1.2');
  });

  testWidgets('recent weights show as chips (max 3) and set the weight', (t) async {
    await _pump(t, sheet(recent: [750, 1200, 300, 999]));
    expect(find.byKey(const Key('wr_750')), findsOneWidget);
    expect(find.byKey(const Key('wr_999')), findsNothing);
    await _tap(t, 'wr_1200');
    expect(_entry(t), '1.2');
  });

  testWidgets('Read from scale: disabled without an adapter, reads a stable weight with one', (t) async {
    await _pump(t, sheet());
    expect(t.widget<AppButton>(find.byKey(const Key('weightScale'))).onPressed, isNull);
    await _pump(t, sheet(scale: MockScale([const ScaleReading(640), const ScaleReading(641)])));
    expect(t.widget<AppButton>(find.byKey(const Key('weightScale'))).onPressed, isNotNull);
    await _tap(t, 'weightScale');
    await t.pump();
    expect(_entry(t), '0.641');
    await _pump(t, sheet(scale: MockScale([null])));
    await _tap(t, 'weightScale');
    await t.pump();
    expect(find.byKey(const Key('weightScaleMsg')), findsOneWidget);
  });

  testWidgets('RTL: the numbers and the keypad are never mirrored', (t) async {
    await _pump(t, sheet(initial: 750), dir: TextDirection.rtl);
    final one = t.getCenter(find.byKey(const Key('wk_1')));
    final three = t.getCenter(find.byKey(const Key('wk_3')));
    expect(one.dx < three.dx, isTrue);
    final minus = t.getCenter(find.byKey(const Key('ws_kg_minus1')));
    final plus = t.getCenter(find.byKey(const Key('ws_kg_plus1')));
    expect(minus.dx < plus.dx, isTrue);
    expect(_entry(t), '0.75');
  });

  testWidgets('fits 360×800 and a tablet without overflow', (t) async {
    await _pump(t, sheet(recent: [750, 1200, 300]));
    expect(t.takeException(), isNull);
    await _pump(t, sheet(recent: [750, 1200, 300]), size: const Size(1024, 768));
    expect(t.takeException(), isNull);
  });

  test('RecentWeights keeps the last 3 distinct, newest first', () {
    expect(RecentWeights.pushed([500, 250, 100], 250), [250, 500, 100]);
    expect(RecentWeights.pushed([500, 250, 100], 750), [750, 500, 250]);
  });
}
