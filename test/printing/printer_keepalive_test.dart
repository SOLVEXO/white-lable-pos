// Fix-round: the Bluetooth link stays open between jobs (idle timeout) and can be opened in the background, so a label prints in seconds.
import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';

import 'framework_test.dart' show FakeTransport;

PrinterProfile _bt(String addr) => PrinterProfile(id: addr, name: 'DT-150LP', route: PrinterRoute.bluetoothClassic, address: addr, role: PrinterRole.label);

void main() {
  PrintDispatcher make(FakeTransport bt, {Duration keep = const Duration(milliseconds: 150)}) =>
      PrintDispatcher(bluetooth: bt, network: FakeTransport(), platform: PrintPlatform.android, reconnectDelay: Duration.zero, keepAlive: keep);

  test('two jobs in a row connect ONCE; the link closes after the idle timeout', () async {
    final bt = FakeTransport();
    final d = make(bt);
    expect((await d.send(_bt('AA'), [1])).ok, isTrue);
    expect((await d.send(_bt('AA'), [2])).ok, isTrue);
    expect(bt.connects, 1);
    expect(bt.writes, hasLength(2));
    expect(bt.disconnects, 0);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(bt.disconnects, 1);
  });

  test('warm-up connects ahead of time: the first print does not connect again', () async {
    final bt = FakeTransport();
    final d = make(bt, keep: const Duration(seconds: 5));
    expect(await d.warmUp(_bt('AA')), isTrue);
    expect(bt.connects, 1);
    expect((await d.send(_bt('AA'), [1])).ok, isTrue);
    expect(bt.connects, 1);
    await d.warmUp(_bt('AA')); // already open: nothing happens
    expect(bt.connects, 1);
  });

  test('a different printer closes the old link first', () async {
    final bt = FakeTransport();
    final d = make(bt, keep: const Duration(seconds: 5));
    await d.send(_bt('AA'), [1]);
    await d.send(_bt('BB'), [1]);
    expect(bt.connects, 2);
    expect(bt.disconnects, 1);
  });

  test('without keep-alive the old behaviour holds: connect, write, disconnect every job', () async {
    final bt = FakeTransport();
    final d = make(bt, keep: Duration.zero);
    await d.send(_bt('AA'), [1]);
    await d.send(_bt('AA'), [2]);
    expect(bt.connects, 2);
    expect(bt.disconnects, 2);
    expect(await d.warmUp(_bt('AA')), isFalse);
  });
}
