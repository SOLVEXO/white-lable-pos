import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/insights/insights_models.dart';

void main() {
  test('parses the server payload and drafts PO lines from reorder suggestions', () {
    final i = Insights.fromJson({
      'days': 30,
      'bestSellers': [{'variantId': 'v1', 'name': 'Tea', 'qty': 40}],
      'reorder': [{'variantId': 'v2', 'productId': 'p2', 'name': 'Milk', 'stock': 3, 'suggestedQty': 24, 'daysOfCover': 1.5, 'estimatedCostMinor': 2400}, {'variantId': 'v3', 'productId': 'p3', 'stock': 1, 'suggestedQty': 0}],
      'slowMovers': [{'variantId': 'v4', 'name': 'Old', 'stock': 90, 'daysOfCover': 200}],
      'marginAlerts': [{'variantId': 'v5', 'name': 'Loss', 'qty': 3, 'marginPercent': -5, 'belowCost': true}],
    });
    expect(i.bestSellers.single.qty, 40);
    expect(i.reorder.first.estimatedCostMinor, 2400);
    expect(i.draftPoLines(), [(variantId: 'v2', qty: 24)]);
    expect(i.slowMovers.single.detail, '200 days of stock');
    expect(i.marginAlerts.single.detail, 'sold below cost');
    expect(i.isEmpty, false);
  });

  test('missing lists and hidden costs parse to an empty, safe result', () {
    final i = Insights.fromJson({'costsHidden': true});
    expect(i.isEmpty, true);
    expect(i.costsHidden, true);
    expect(i.draftPoLines(), isEmpty);
  });
}
