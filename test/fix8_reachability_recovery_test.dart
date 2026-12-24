// FIX-8: after Wi-Fi comes back (or the app resumes) the till is online again within seconds — the probe runs at once, ignores the back-off,
// and is not stuck behind a probe that started on the old network.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a connectivity change probes immediately even while the circuit is open and backed off', () async {
    var online = false;
    final changes = StreamController<void>.broadcast();
    final r = ReachabilityService(probe: (_) async => online, connectivityChanges: changes.stream, openFor: const Duration(seconds: 15), maxOpenFor: const Duration(seconds: 15));
    r.start();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await r.check(force: true);
    await r.check(force: true);
    expect(r.link.value, ServerLink.local);
    expect(await r.check(), isFalse, reason: 'normally the 15 s pause is respected');

    online = true;
    changes.add(null); // Wi-Fi is back
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(r.link.value, ServerLink.up, reason: 'no waiting for the next back-off tick');
    r.onClose();
    await changes.close();
  });

  test('a resume is not blocked by a probe that is still hanging on the old network', () async {
    final hang = Completer<bool>();
    var calls = 0;
    final r = ReachabilityService(probe: (_) {
      calls++;
      return calls == 1 ? hang.future : Future.value(true);
    });
    unawaited(r.check()); // the first probe hangs
    final ok = await r.recheckNow();
    expect(ok, isTrue);
    expect(r.link.value, ServerLink.up);
    hang.complete(false);
    r.onClose();
  });

  test('while the server still does not answer after a change, it retries quickly (1 s, 2 s …)', () async {
    var tries = 0;
    final r = ReachabilityService(probe: (_) async => ++tries >= 3);
    await r.recheckNow(); // fails, schedules 1 s retry
    await Future<void>.delayed(const Duration(milliseconds: 3500));
    expect(tries, greaterThanOrEqualTo(3));
    expect(r.link.value, ServerLink.up);
    r.onClose();
  });
}
