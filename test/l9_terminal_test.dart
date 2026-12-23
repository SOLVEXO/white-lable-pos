import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/terminal/vendor_sdk.dart';

void main() {
  test('detects terminals by maker / brand / model, plain phones are none', () {
    expect(TerminalDetector.detect(const DeviceIdentity(manufacturer: 'SUNMI', model: 'V2s')), TerminalVendor.sunmi);
    expect(TerminalDetector.detect(const DeviceIdentity(manufacturer: 'iMin', model: 'Swift 1')), TerminalVendor.imin);
    expect(TerminalDetector.detect(const DeviceIdentity(manufacturer: 'PAX', model: 'A920')), TerminalVendor.pax);
    expect(TerminalDetector.detect(const DeviceIdentity(manufacturer: 'Newland', model: 'N910')), TerminalVendor.newland);
    expect(TerminalDetector.detect(const DeviceIdentity(manufacturer: 'samsung', brand: 'samsung', model: 'SM-A546E')), TerminalVendor.none);
    expect(TerminalDetector.detect(const DeviceIdentity()), TerminalVendor.none);
  });

  test('no adapter registered → no SDK (every caller keeps its normal path)', () {
    expect(VendorSdkRegistry().forDevice(const DeviceIdentity(manufacturer: 'SUNMI')), isNull);
    final reg = VendorSdkRegistry(adapters: {TerminalVendor.sunmi: () => MockVendorSdk()});
    expect(reg.forDevice(const DeviceIdentity(manufacturer: 'SUNMI'))!.vendor, TerminalVendor.sunmi);
    expect(reg.forDevice(const DeviceIdentity(manufacturer: 'Google')), isNull);
  });

  test('built-in printer is used when it works, the normal printer when it does not or there is none', () async {
    final sdk = MockVendorSdk();
    var fallbackCalls = 0;
    Future<bool> fb(List<int> b) async {
      fallbackCalls++;
      return true;
    }

    expect(await printWithFallback(sdk, [1, 2], fb), true);
    expect(sdk.printed.single, [1, 2]);
    expect(fallbackCalls, 0);
    expect(await printWithFallback(MockVendorSdk(printOk: false), [3], fb), true);
    expect(fallbackCalls, 1);
    expect(await printWithFallback(null, [4], fb), true);
    expect(fallbackCalls, 2);
    expect(await printWithFallback(MockVendorSdk(vendor: TerminalVendor.pax), [5], fb), true); // pax mock has a printer
  });

  test('mock honours its feature set (no drawer / display on a PAX)', () async {
    final pax = MockVendorSdk(vendor: TerminalVendor.pax);
    expect(await pax.openCashDrawer(), false);
    expect(await pax.showOnCustomerDisplay('hi'), false);
    final sunmi = MockVendorSdk();
    expect(await sunmi.openCashDrawer(), true);
    expect(await sunmi.showOnCustomerDisplay('Total', '270'), true);
    expect(sunmi.display.single, 'Total\n270');
    expect(sunmi.drawerOpens, 1);
  });
}
