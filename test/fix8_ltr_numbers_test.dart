// FIX-8: in an RTL (Urdu) screen amounts and numeric pads never mirror.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/core/design/design.dart';

Widget _rtl(Widget child) => MaterialApp(
  home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: Center(child: child))),
);

void main() {
  testWidgets('AmountText keeps "Rs500.00" in reading order inside RTL (animated and static)', (t) async {
    for (final animate in [true, false]) {
      await t.pumpWidget(_rtl(AmountText('Rs500.00', animate: animate)));
      await t.pump(const Duration(seconds: 1));
      final ctx = t.element(find.byType(AmountText));
      expect(Directionality.of(ctx), TextDirection.rtl); // the screen stays RTL …
      final inner = t.element(find.descendant(of: find.byType(AmountText), matching: find.byType(Directionality)).first);
      expect(Directionality.of(inner), TextDirection.ltr); // … the amount itself is LTR
    }
    await t.pumpWidget(_rtl(const AmountText('Rs500.00')));
    await t.pump(const Duration(seconds: 1));
    final r = t.getTopLeft(find.text('R'));
    final s = t.getTopLeft(find.text('s'));
    final five = t.getTopLeft(find.text('5'));
    expect(r.dx < s.dx && s.dx < five.dx, isTrue, reason: 'R, s, 5 must run left to right');
  });

  testWidgets('PinPad keys stay 1-2-3 in RTL', (t) async {
    await t.pumpWidget(_rtl(PinPad(onDigit: (_) {}, onBackspace: () {})));
    await t.pump();
    final one = t.getCenter(find.text('1')).dx;
    final two = t.getCenter(find.text('2')).dx;
    final three = t.getCenter(find.text('3')).dx;
    expect(one < two && two < three, isTrue);
  });
}
