// FIX-6 (app side): the owner's review list explains a promotion that took an item below cost.
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';

void main() {
  test('promotion_below_cost reads as a plain sentence in the review list', () {
    final f = PosSaleFlag.fromJson({'type': 'promotion_below_cost', 'detail': {'totalBelowByMinor': 100, 'lines': []}});
    expect(f.description, contains('below its cost'));
    expect(f.description, contains('100'));
  });
}
