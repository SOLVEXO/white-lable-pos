import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_report_model.dart';

void main() {
  test(
    'top product with a weighed (fractional) qty parses instead of throwing',
    () {
      final p = PosTopProduct.fromJson({
        'productId': 'p1',
        'name': 'Tomatoes',
        'qty': 0.75,
        'revenue': 150,
      });
      expect(p.qty, 1);
      expect(p.revenue, 150);
    },
  );

  test('whole qty still parses', () {
    expect(
      PosTopProduct.fromJson({
        'productId': 'p',
        'name': 'n',
        'qty': 3,
        'revenue': 1,
      }).qty,
      3,
    );
  });
}
