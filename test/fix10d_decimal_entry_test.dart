// FIX-10d: kg items take a decimal quantity (up to 3 decimals, kg / g, ±0.1 steps) on PO create/edit, receiving, stock count and stock adjust;
// unit items keep whole-number steppers; a PO with kg quantities is never rounded on edit.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_inventory_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_supply_models.dart';
import 'package:solvexo_pos/app/modules/pos_inventory/controllers/inv_adjust_controller.dart';
import 'package:solvexo_pos/app/modules/pos_inventory/controllers/inv_count_controller.dart';
import 'package:solvexo_pos/app/modules/pos_supply/controllers/po_form_controller.dart';
import 'package:solvexo_pos/app/modules/pos_supply/controllers/receive_controller.dart';
import 'package:solvexo_pos/core/design/design.dart';

import 'support/g34_fixtures.dart';
import 'support/sale_harness.dart' show MockPosRepository;

Map<String, dynamic> kgLine({num ordered = 0.75, num received = 0}) => {
  ...poLineJson(name: 'Apples', ordered: 1),
  'quantityOrdered': ordered,
  'quantityReceived': received,
  'quantityRemaining': ordered - received,
  'soldByWeight': true,
};

void main() {
  late MockPosRepository repo;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    Get.testMode = true;
    registerFallbackValue(<String, dynamic>{});
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({'store_id': 'st1'});
    Get.reset();
    repo = MockPosRepository();
    when(() => repo.lastErrorCode).thenReturn(null);
    when(() => repo.lastErrorReasons).thenReturn(const []);
  });
  Future<void> pause([int ms = 40]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  group('DecimalQtyInput parsing', () {
    test(
      'kg: up to 3 decimals; more is refused; empty / dot / negative are null',
      () {
        expect(DecimalQtyInput.parseKg('0.75', grams: false), 0.75);
        expect(DecimalQtyInput.parseKg('2', grams: false), 2);
        expect(DecimalQtyInput.parseKg('0.123', grams: false), 0.123);
        expect(DecimalQtyInput.parseKg('0.1234', grams: false), isNull);
        expect(DecimalQtyInput.parseKg('', grams: false), isNull);
        expect(DecimalQtyInput.parseKg('.', grams: false), isNull);
        expect(DecimalQtyInput.parseKg('-1', grams: false), isNull);
      },
    );
    test('grams: whole grams → kg exactly', () {
      expect(DecimalQtyInput.parseKg('750', grams: true), 0.75);
      expect(DecimalQtyInput.parseKg('1', grams: true), 0.001);
      expect(DecimalQtyInput.parseKg('1250', grams: true), 1.25);
      expect(DecimalQtyInput.parseKg('7.5', grams: true), isNull);
    });
  });

  group('DecimalQtyInput widget', () {
    Future<List<num>> mount(
      WidgetTester t, {
      num start = 0.3,
      bool weighed = true,
      num? max,
    }) async {
      final seen = <num>[];
      final v = ValueNotifier<num>(start);
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Center(
              child: ValueListenableBuilder<num>(
                valueListenable: v,
                builder: (_, val, __) => QtyInput(
                  weighed: weighed,
                  value: val,
                  max: max,
                  onChanged: (n) {
                    seen.add(n);
                    v.value = n;
                  },
                ),
              ),
            ),
          ),
        ),
      );
      return seen;
    }

    testWidgets(
      '+ / − step by 0.1 kg and stay exact (0.3 + 0.1 + 0.1 = 0.5, not 0.5000000000000001)',
      (t) async {
        final seen = await mount(t);
        await t.tap(find.byKey(const Key('decQtyPlus')));
        await t.pump();
        await t.tap(find.byKey(const Key('decQtyPlus')));
        await t.pump();
        expect(seen, [0.4, 0.5]);
        await t.tap(find.byKey(const Key('decQtyMinus')));
        expect(seen.last, 0.4);
        expect(find.widgetWithText(TextField, '0.4'), findsOneWidget);
      },
    );

    testWidgets('typing 0.75 reports 0.75; a 4th decimal is not accepted', (
      t,
    ) async {
      final seen = await mount(t, start: 0);
      await t.enterText(find.byKey(const Key('decQtyField')), '0.75');
      expect(seen.last, 0.75);
      await t.enterText(find.byKey(const Key('decQtyField')), '0.7512');
      expect(find.widgetWithText(TextField, '0.7512'), findsNothing);
      expect(seen.last, 0.75);
    });

    testWidgets('g toggle: type 750 → 0.75 kg; back to kg shows 0.75', (
      t,
    ) async {
      final seen = await mount(t, start: 0);
      await t.tap(find.byKey(const Key('decQtyG')));
      await t.pump();
      await t.enterText(find.byKey(const Key('decQtyField')), '750');
      expect(seen.last, 0.75);
      await t.tap(find.byKey(const Key('decQtyKg')));
      await t.pump();
      expect(find.widgetWithText(TextField, '0.75'), findsOneWidget);
    });

    testWidgets('max is respected by the + button', (t) async {
      final seen = await mount(t, start: 0.95, max: 1);
      await t.tap(find.byKey(const Key('decQtyPlus')));
      expect(seen.last, 1);
      await t.pump();
      await t.tap(find.byKey(const Key('decQtyPlus')), warnIfMissed: false);
      expect(seen.last, 1);
    });

    testWidgets(
      'a unit item keeps the whole-number stepper (no decimal field)',
      (t) async {
        await mount(t, start: 3, weighed: false);
        expect(find.byType(QuantityStepper), findsOneWidget);
        expect(find.byKey(const Key('decQtyField')), findsNothing);
      },
    );
  });

  group('PO create / edit', () {
    Future<PoFormController> make({String? orderId}) async {
      when(
        () => repo.getSuppliers('st1'),
      ).thenAnswer((_) async => supplierList([supplier()], cur: usd));
      final c = PoFormController(
        repository: repo,
        storeId: 'st1',
        orderId: orderId,
        searchDebounce: const Duration(milliseconds: 5),
      );
      c.onInit();
      await pause();
      return c;
    }

    test(
      'editing a PO with 0.75 kg loads 0.75 (never rounded to 1) and sends 0.75 again',
      () async {
        when(() => repo.getSupplyOrder('st1', 'po1')).thenAnswer(
          (_) async => PoDetail(
            order: po(
              items: [
                kgLine(ordered: 0.75),
                poLineJson(
                  id: 'li2',
                  variantId: 'v2',
                  name: 'Cups',
                  ordered: 12,
                ),
              ],
            ),
            cur: usd,
          ),
        );
        final c = await make(orderId: 'po1');
        expect(c.lines[0].weighed, isTrue);
        expect(c.lines[0].qty.value, 0.75);
        expect(c.lines[1].weighed, isFalse);
        expect(c.lines[1].qty.value, 12);
        Map<String, dynamic>? sent;
        when(() => repo.updateSupplyOrder('st1', 'po1', any())).thenAnswer((
          i,
        ) async {
          sent = i.positionalArguments[2] as Map<String, dynamic>;
          return (
            success: true,
            message: null,
            code: null,
            order: po(status: 'draft'),
          );
        });
        expect(await c.submit(), isNotNull);
        final items = sent!['items'] as List;
        expect(items[0]['quantityOrdered'], 0.75);
        expect(items[1]['quantityOrdered'], 12);
        c.onClose();
      },
    );

    test(
      'a new kg line takes 2.250 kg; below 0.001 kg cannot be submitted; a unit line still needs 1',
      () async {
        final c = await make();
        c.pickSupplier(supplier());
        c.addProduct(
          InvRow.fromJson({
            'variantId': 'v9',
            'productId': 'p',
            'productName': 'Rice',
            'stock': 5,
            'soldByWeight': true,
            'costMinor': 100,
          }),
        );
        expect(c.lines.single.weighed, isTrue);
        c.lines.single.qty.value = 2.25;
        expect(c.buildPayload()!['items'][0]['quantityOrdered'], 2.25);
        expect(c.totalMinor, 225);
        c.lines.single.qty.value = 0;
        expect(c.buildPayload(), isNull);
        c.addProduct(invRow(id: 'v1'));
        expect(c.lines.last.weighed, isFalse);
        c.onClose();
      },
    );
  });

  group('receiving', () {
    Future<ReceiveController> mount() async {
      when(() => repo.getSupplyOrder('st1', 'po1')).thenAnswer(
        (_) async => PoDetail(
          order: po(
            items: [
              kgLine(ordered: 2.5),
              poLineJson(id: 'li2', variantId: 'v2', ordered: 5),
            ],
          ),
          cur: usd,
        ),
      );
      final c = ReceiveController(
        orderId: 'po1',
        repository: repo,
        storeId: 'st1',
      );
      c.onInit();
      await pause();
      return c;
    }

    test(
      'kg line: 0.6 good + 0.15 damaged is sent exactly; the cap is what is still due, to the gram',
      () async {
        final c = await mount();
        final kg = c.lines[0];
        expect(kg.weighed, isTrue);
        kg.good.value = 0.6;
        kg.damaged.value = 0.15;
        expect(kg.total, 0.75);
        expect(c.maxFor(kg, good: true), 2.35); // 2.5 − 0.15 damaged
        expect(c.maxFor(kg, good: false), 1.9);
        final line = c.buildPayload()!['lines'][0];
        expect(line['qtyGood'], 0.6);
        expect(line['qtyDamaged'], 0.15);
      },
    );

    test('unit line: the cap stays a whole number', () async {
      final c = await mount();
      final u = c.lines[1];
      u.damaged.value = 1;
      expect(u.weighed, isFalse);
      expect(c.maxFor(u, good: true), 4);
    });
  });

  group('stock count', () {
    test(
      'a kg count keeps its decimals (0.75, not 1) and re-opens at 0.75',
      () async {
        final json = {
          '_id': 'c1',
          'status': 'open',
          'createdAt': '2026-11-08T09:30:00.000Z',
          'items': [
            {
              '_id': 'i1',
              'variantId': 'v1',
              'productName': 'Apples',
              'systemQty': 12.5,
              'countedQty': 0.75,
              'soldByWeight': true,
            },
          ],
        };
        final cnt = InvCount.fromJson(json);
        when(
          () => repo.listInventoryCounts('s1'),
        ).thenAnswer((_) async => [cnt]);
        when(
          () => repo.getInventoryCount('s1', 'c1'),
        ).thenAnswer((_) async => cnt);
        when(() => repo.enterInventoryCount('s1', 'c1', 'i1', 1.25)).thenAnswer(
          (_) async => (success: true, message: null, code: null, count: cnt),
        );
        final c = InvCountController(
          repository: repo,
          storeId: 's1',
          role: 'manager',
        );
        await c.load();
        c.select(cnt.items.single);
        expect(c.qty.value, 0.75);
        c.setQty(1.25);
        expect(await c.saveCurrent(), isTrue);
        verify(
          () => repo.enterInventoryCount('s1', 'c1', 'i1', 1.25),
        ).called(1);
      },
    );
  });

  group('stock adjust', () {
    test(
      'a kg item: +0.3 then +0.4 is 0.7, the preview reads in kg, and the delta is sent as a decimal',
      () async {
        final c = InvAdjustController(
          variantId: 'v1',
          currentStock: 9.3,
          weighed: true,
          repository: repo,
          storeId: 's1',
        );
        c.step(0.3);
        c.step(0.4);
        expect(c.delta.value, 0.7);
        c.pickReason('restocked');
        expect(c.preview, 'Stock goes from 9.300 kg to 10.000 kg.');
        when(
          () => repo.adjustInventory(
            any(),
            any(),
            delta: any(named: 'delta'),
            reason: any(named: 'reason'),
            note: any(named: 'note'),
            locationId: any(named: 'locationId'),
            approverToken: any(named: 'approverToken'),
          ),
        ).thenAnswer(
          (_) async => (
            success: true,
            message: 'ok',
            code: null,
            data: <String, dynamic>{},
          ),
        );
        expect(await c.submit(), isTrue);
        verify(
          () => repo.adjustInventory(
            's1',
            'v1',
            delta: 0.7,
            reason: 'restocked',
            note: any(named: 'note'),
            locationId: any(named: 'locationId'),
            approverToken: any(named: 'approverToken'),
          ),
        ).called(1);
      },
    );
  });
}
