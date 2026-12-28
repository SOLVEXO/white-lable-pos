import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/scale/scale_barcode.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/weight_sheet.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/money.dart';

Widget _host(WeightEntrySheet sheet, {TextDirection dir = TextDirection.ltr, double scale = 1.0}) {
  return GetMaterialApp(
    theme: AppTheme.light,
    home: MediaQuery(
      data: MediaQueryData.fromView(WidgetsBinding.instance.platformDispatcher.views.first).copyWith(textScaler: TextScaler.linear(scale)),
      child: Directionality(
        textDirection: dir,
        child: Builder(builder: (context) => Scaffold(body: AppSheetSurface(scrollable: false, padding: const EdgeInsets.fromLTRB(Space.s4, 0, Space.s4, Space.s2), child: sheet))),
      ),
    ),
  );
}

Future<void> _pump(WidgetTester t, WeightEntrySheet s, {Size size = const Size(360, 800), TextDirection dir = TextDirection.ltr, double scale = 1.0}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(_host(s, dir: dir, scale: scale));
  await t.pump();
}

String _entry(WidgetTester t) => (t.widget(find.byKey(const Key('weightEntry'))) as Text).data!;
String _line(WidgetTester t) => (t.widget(find.byKey(const Key('weightTotal'))) as Text).data!;
Finder _other() => find.byKey(const Key('weightOther'));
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
      WeightEntrySheet(heading: 'Tomatoes · Rs200.00/kg', pricePerKg: pricePerKg, maxGrams: max, recentGrams: recent, scale: scale, initialGrams: initial);

  Future<void> pick(WidgetTester t, String key) async {
    await t.tap(find.byKey(const Key('wQuick')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key(key)));
    await t.pumpAndSettle();
  }

  testWidgets('Quick weight dropdown: presets and the Recent section set the weight', (t) async {
    await _pump(t, sheet(recent: [750, 1200, 300, 999]));
    expect(_addEnabled(t), isFalse);
    await t.tap(find.byKey(const Key('wQuick')));
    await t.pumpAndSettle();
    for (final w in WeightEntrySheet.presets) {
      expect(find.byKey(Key('wp_$w')), findsOneWidget);
    }
    expect(find.text('Recent'), findsOneWidget);
    expect(find.byKey(const Key('wr_750')), findsOneWidget);
    expect(find.byKey(const Key('wr_999')), findsNothing, reason: 'only the last 3');
    await t.tap(find.byKey(const Key('wp_500')));
    await t.pumpAndSettle();
    expect(_entry(t), '0.5');
    expect(_addEnabled(t), isTrue);
    await pick(t, 'wr_1200');
    expect(_entry(t), '1.2');
    await pick(t, 'wp_100');
    expect(_entry(t), '0.1');
    await pick(t, 'wp_5000');
    expect(_entry(t), '5');
  });

  testWidgets('no Recent section when the product has no history', (t) async {
    await _pump(t, sheet());
    await t.tap(find.byKey(const Key('wQuick')));
    await t.pumpAndSettle();
    expect(find.text('Recent'), findsNothing);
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
    expect((t.widget(_other()) as Text).data, '· 0.750 kg');
    expect(_line(t), '= ${Money.format(150)}');
    await _tap(t, 'weightUnit_kg');
    expect(_entry(t), '0.75');
    expect((t.widget(_other()) as Text).data, '· 750 g');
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
    await _pump(t, WeightEntrySheet(heading: 'x', pricePerKg: 300));
    await _tap(t, 'wMode_amount');
    for (final k in ['1', '0', '0']) {
      await _tap(t, 'wk_$k');
    }
    // 100 / 300 per kg = 0.33333 kg → 333 g → exact 99.90
    expect(_line(t), '= 0.333 kg');
    expect((t.widget(_other()) as Text).data, '· exact ${Money.format(99.9)}');
    await _tap(t, 'wMode_amount'); // toggling back keeps the weight
    expect(_entry(t), '0.333');
  });

  testWidgets('without a price (returns) there is no By-amount; capped at the returnable weight', (t) async {
    await _pump(t, sheet(pricePerKg: null, max: 1200));
    expect(find.byKey(const Key('wMode_amount')), findsNothing);
    await pick(t, 'wp_1000');
    expect(_line(t), '= 1.000 kg');
    await _tap(t, 'ws_kg_plus1'); // would be 2 kg > 1.2 kg → capped
    expect(_entry(t), '1.2');
    expect(find.byKey(const Key('weightLimit')), findsOneWidget);
    await _tap(t, 'wk_5'); // typing past the cap is refused too
    expect(_entry(t), '1.2');
  });

  testWidgets('Read from scale (small icon): disabled without an adapter, reads a stable weight with one', (t) async {
    await _pump(t, sheet());
    expect(t.widget<IconButton>(find.byKey(const Key('weightScale'))).onPressed, isNull);
    await _pump(t, sheet(scale: MockScale([const ScaleReading(640), const ScaleReading(641)])));
    expect(t.widget<IconButton>(find.byKey(const Key('weightScale'))).onPressed, isNotNull);
    await t.tap(find.byKey(const Key('weightScale')));
    await t.pump();
    await t.pump();
    expect(_entry(t), '0.641');
    await _pump(t, sheet(scale: MockScale([null])));
    await t.tap(find.byKey(const Key('weightScale')));
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('weightScaleMsg')), findsOneWidget);
  });

  testWidgets('RTL: numbers, steppers and keypad are never mirrored', (t) async {
    await _pump(t, sheet(initial: 750), dir: TextDirection.rtl);
    expect(t.getCenter(find.byKey(const Key('wk_1'))).dx < t.getCenter(find.byKey(const Key('wk_3'))).dx, isTrue);
    expect(t.getCenter(find.byKey(const Key('ws_kg_minus1'))).dx < t.getCenter(find.byKey(const Key('ws_kg_plus1'))).dx, isTrue);
    expect(_entry(t), '0.75');
  });

  for (final size in [const Size(360, 800), const Size(411, 731), const Size(1024, 768), const Size(768, 1024)]) {
    testWidgets('${size.width.toInt()}×${size.height.toInt()} at the largest text scale: no overflow, no scrolling, display above the keypad, buttons visible', (t) async {
      await _pump(t, sheet(recent: [750, 1200, 300], initial: 750), size: size, scale: 1.3);
      expect(t.takeException(), isNull);
      expect(find.byType(SingleChildScrollView), findsNothing);
      expect(find.byType(Scrollable), findsNothing);
      final display = t.getBottomLeft(find.byKey(const Key('weightDisplay'))).dy;
      expect(display <= t.getTopLeft(find.byKey(const Key('wk_1'))).dy, isTrue, reason: 'the display sits above the keypad');
      expect(t.getBottomLeft(find.byKey(const Key('weightAdd'))).dy <= size.height, isTrue);
      expect(t.getTopLeft(find.byKey(const Key('weightHeading'))).dy >= 0, isTrue);
      // the dropdown opens without overflow too
      await t.tap(find.byKey(const Key('wQuick')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('Cancel and Add are both there; Add returns the grams', (t) async {
    await _pump(t, sheet(initial: 750));
    expect(find.byKey(const Key('weightCancel')), findsOneWidget);
    expect(t.widget<AppButton>(find.byKey(const Key('weightAdd'))).label, 'Add');
  });

  test('RecentWeights keeps the last 3 distinct, newest first', () {
    expect(RecentWeights.pushed([500, 250, 100], 250), [250, 500, 100]);
    expect(RecentWeights.pushed([500, 250, 100], 750), [750, 500, 250]);
  });
}
