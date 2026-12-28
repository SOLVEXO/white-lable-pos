// B6 — typing into the kg field never leaves stray zeros ("00.6"), and tapping the field selects the "0" so typing replaces it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/core/design/design.dart';

void main() {
  Future<void> pump(WidgetTester t, void Function(num) on) => t.pumpWidget(MaterialApp(theme: AppTheme.light, home: Scaffold(body: Center(child: DecimalQtyInput(value: 0, onChanged: on)))));

  testWidgets('"0" then typing 0.6 does not give 00.6', (t) async {
    num v = -1;
    await pump(t, (x) => v = x);
    final f = find.byKey(const Key('decQtyField'));
    await t.tap(f);
    await t.pump();
    await t.enterText(f, '00.6');
    await t.pump();
    expect((t.widget(f) as TextField).controller!.text, '0.6');
    expect(v, 0.6);
    await t.enterText(f, '06');
    await t.pump();
    expect((t.widget(f) as TextField).controller!.text, '6');
    expect(v, 6);
  });

  testWidgets('tapping into the field selects the 0 (typing replaces it)', (t) async {
    await pump(t, (_) {});
    final f = find.byKey(const Key('decQtyField'));
    await t.tap(f);
    await t.pump();
    final c = (t.widget(f) as TextField).controller!;
    expect(c.selection.start, 0);
    expect(c.selection.end, c.text.length);
  });
}
