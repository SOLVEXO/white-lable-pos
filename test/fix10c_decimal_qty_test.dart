import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/insights/insights_models.dart';
import 'package:solvexo_pos/app/data/models/inventory/inventory_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_biz_report_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_credit_note_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_dashboard_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_inventory_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_report_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_stock_ops_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_supply_models.dart';
import 'package:solvexo_pos/utils/qty_format.dart';
import 'package:solvexo_pos/utils/sale_ledger.dart';

/// FIX-10c — quantities of weighed items are decimal kg everywhere; whole-unit items stay whole. A parse must never throw or truncate.
void main() {
  group('formatQty / addQty', () {
    test('weighed shows 3 decimals and the unit, units are whole numbers', () {
      expect(formatQty(0.75, unit: 'kg'), '0.750 kg');
      expect(formatQty(2, unit: 'kg'), '2.000 kg');
      expect(formatQty(3), '3');
      expect(formatQty(3.0), '3');
      expect(formatQty(0.5), '0.5');
    });
    test('0.3 + 0.4 kg = 0.7 kg (no float noise)', () {
      expect(addQty(0.3, 0.4), 0.7);
      expect(formatQty(addQty(0.3, 0.4), unit: 'kg'), '0.700 kg');
      expect(0.1 + 0.2 == 0.3, isFalse); // the plain double sum is the trap
      expect(addQty(0.1, 0.2), 0.3);
    });
    test('parseQty never truncates', () {
      expect(parseQty(0.75), 0.75);
      expect(parseQty('1.25'), 1.25);
      expect(parseQty(null), isNull);
    });
  });

  test(
    'daily-report top products: a mixed list (units + weighed) parses and keeps the unit',
    () {
      final list = [
        for (final j in [
          {'productId': 'a', 'name': 'Tea', 'qty': 3, 'revenue': 300},
          {
            'productId': 'b',
            'name': 'Tomatoes',
            'qty': 0.75,
            'unit': 'kg',
            'revenue': 150,
          },
        ])
          PosTopProduct.fromJson(j),
      ];
      expect(list[0].qty, 3);
      expect(list[0].unit, isNull);
      expect(list[1].qty, 0.75);
      expect(formatQty(list[1].qty, unit: list[1].unit), '0.750 kg');
      expect(formatQty(list[0].qty, unit: list[0].unit), '3');
    },
  );

  test('dashboard pulse: top products and low stock keep decimals', () {
    final d = PosDashboard.fromJson({
      'topProducts': [
        {'name': 'Tomatoes', 'qty': 0.7, 'unit': 'kg', 'revenue': 140},
        {'name': 'Tea', 'qty': 2, 'revenue': 20},
      ],
      'lowStock': {
        'count': 1,
        'items': [
          {'name': 'Tomatoes', 'stock': 1.25},
        ],
      },
    });
    expect(d.topProducts[0].qty, 0.7);
    expect(d.topProducts[0].unit, 'kg');
    expect(d.topProducts[1].qty, 2);
    expect(d.lowStock.single.stock, 1.25);
  });

  test(
    'insights: best sellers, slow movers and reorder suggestions keep decimal kg + unit',
    () {
      final i = Insights.fromJson({
        'days': 30,
        'bestSellers': [
          {'variantId': 'w', 'name': 'Tomatoes', 'qty': 0.75, 'unit': 'kg'},
          {'variantId': 'u', 'name': 'Tea', 'qty': 40},
        ],
        'slowMovers': [
          {
            'variantId': 'w',
            'name': 'Tomatoes',
            'stock': 19.25,
            'unit': 'kg',
            'daysOfCover': 770,
          },
        ],
        'reorder': [
          {
            'variantId': 'w',
            'productId': 'p',
            'name': 'Tomatoes',
            'stock': 1.5,
            'suggestedQty': 4,
            'unit': 'kg',
          },
        ],
      });
      expect(i.bestSellers[0].qty, 0.75);
      expect(
        formatQty(i.bestSellers[0].qty, unit: i.bestSellers[0].unit),
        '0.750 kg',
      );
      expect(
        formatQty(i.bestSellers[1].qty, unit: i.bestSellers[1].unit),
        '40',
      );
      expect(i.slowMovers.single.qty, 19.25);
      expect(i.reorder.single.stock, 1.5);
      expect(i.draftPoLines().single.qty, 4);
    },
  );

  test('stock: product / inventory models keep a fractional stock', () {
    final low = LowStockItem.fromJson({
      'productId': 'p',
      'name': 'Tomatoes',
      'stock': 19.25,
    });
    expect(low.stock, 19.25);
    final whole = LowStockItem.fromJson({
      'productId': 'p',
      'name': 'Tea',
      'stock': 7,
    });
    expect(whole.stock, 7);
    expect('${whole.stock}', '7'); // an int stays an int: no "7.0" on screen
  });

  test('purchase order lines: ordered / received / remaining kg', () {
    final l = PoLine.fromJson({
      '_id': 'l',
      'variantId': 'v',
      'productId': 'p',
      'name': 'Tomatoes',
      'quantityOrdered': 5.5,
      'quantityReceived': 0.7,
      'quantityDamaged': 0.1,
      'quantityRemaining': 4.7,
    });
    expect(l.ordered, 5.5);
    expect(l.received, 0.7);
    expect(l.damaged, 0.1);
    expect(l.remaining, 4.7);
  });

  test('expiring lots keep decimals', () {
    final t = ExpiringLot.fromJson({
      'lotId': 'x',
      'remaining': 2.5,
      'daysLeft': 3,
    });
    expect(t.remaining, 2.5);
    expect(t.daysLeft, 3);
  });

  test('credit note line qty keeps kg', () {
    final c = PosCreditNoteLine.fromJson({
      'name': 'Tomatoes',
      'qty': 0.25,
      'netMinor': 5000,
      'taxMinor': 0,
      'totalMinor': 5000,
    });
    expect(c.qty, 0.25);
  });

  test('product report rows: weighed qty sold / returned + unit', () {
    final r = ProductRow.fromJson({
      'name': 'Tomatoes',
      'qtySold': 0.75,
      'qtyReturned': 0.25,
      'unit': 'kg',
      'netSalesMinor': 10000,
    });
    expect(formatQty(r.qtySold, unit: r.unit), '0.750 kg');
    expect(formatQty(r.qtyReturned, unit: r.unit), '0.250 kg');
  });

  test(
    'offline return of a weighed line: the ledger works in exact grams (0.3 + 0.4 kg = 0.7 kg)',
    () {
      final sale = LedgerSale.fromServerSale({
        'items': [
          {
            'name': 'Tomatoes',
            'qty': 1.0,
            'soldBy': 'weight',
            'weightGrams': 1000,
            'priceMinor': 20000,
            'lineTotalMinor': 20000,
            'taxMinor': 0,
            'refundedQty': 0.3,
            'variantId': 'v',
            'productId': 'p',
          },
        ],
        'payments': [
          {'method': 'cash', 'amountMinor': 20000},
        ],
        'totalMinor': 20000,
      }, exponent: 2);
      final line = sale.lines.single;
      expect(line.qty, 1000);
      expect(line.returnedQty, 300);
      expect(line.returnable, 700);
    },
  );

  test('"Manager PIN needed" is only for a real 403 POS_PIN_REQUIRED', () {
    expect(
      ReportFailureLog.isPinRequired(403, {
        'code': 'POS_PIN_REQUIRED',
        'message': 'x',
      }),
      isTrue,
    );
    expect(
      ReportFailureLog.isPinRequired(403, {
        'message': {'code': 'POS_PIN_REQUIRED'},
      }),
      isTrue,
    );
    expect(ReportFailureLog.isPinRequired(403, {'code': 'FORBIDDEN'}), isFalse);
    expect(
      ReportFailureLog.isPinRequired(500, {'code': 'POS_PIN_REQUIRED'}),
      isFalse,
    );
    expect(ReportFailureLog.isPinRequired(401, null), isFalse);
    expect(ReportFailureLog.isPinRequired(null, 'oops'), isFalse);
  });
}
