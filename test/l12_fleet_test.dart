import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/fleet/fleet.dart';

void main() {
  test('heartbeat body: no secrets, location only when given', () {
    final b = heartbeatBody(queueSize: 3, employeeName: 'Ali');
    expect(b['queueSize'], 3);
    expect(b.containsKey('lat'), false);
    expect(b.keys.any((k) => k.toLowerCase().contains('pin') || k.toLowerCase().contains('token')), false);
    expect(heartbeatBody(queueSize: 0, lat: 24.8, lng: 67.0)['lat'], 24.8);
  });

  test('versions compare numerically', () {
    expect(compareVersions('1.0.10', '1.0.9'), 1);
    expect(compareVersions('1.0.4+111', '1.0.4'), 0);
    expect(compareVersions('1.0.3', '1.0.4'), -1);
  });

  test('What\'s new: silent on a fresh install, shown once after an update', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await WhatsNewTracker(current: '1.0.4').sinceToShow(), isNull); // fresh install records 1.0.4
    expect(await WhatsNewTracker(current: '1.0.4').sinceToShow(), isNull); // same version: nothing
    final up = WhatsNewTracker(current: '1.0.5');
    expect(await up.sinceToShow(), '1.0.4'); // updated
    await up.markShown();
    expect(await up.sinceToShow(), isNull); // not twice
  });

  test('notes for a later release are not shown early', () {
    final t = WhatsNewTracker(current: '1.0.5');
    final notes = [const WhatsNewNote(version: '1.0.6', title: 'Later', items: []), const WhatsNewNote(version: '1.0.5', title: 'Now', items: ['x'])];
    expect(t.relevant(notes).map((n) => n.title), ['Now']);
  });
}
