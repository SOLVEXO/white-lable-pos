import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// The printer profiles of THIS device (local only), plus the one-time migration of the old single-printer settings.
class PrinterProfileStore {
  static const key = 'pos_printer_profiles_v1';
  static const _migratedKey = 'pos_printer_profiles_migrated_v1';
  static const legacyReceiptId = 'receipt-main';

  Future<List<PrinterProfile>> load() async => PrinterProfile.decodeList(await AppPreferences.getString(key));

  Future<void> save(List<PrinterProfile> profiles) => AppPreferences.setString(key, PrinterProfile.encodeList(profiles));

  /// Turns today's single printer (address/name/kind + paper/copies/drawer) into the receipt profile — once, only when there is a saved
  /// printer and no profiles yet. The legacy keys are left in place (they keep being mirrored), so an older build still finds its printer.
  /// A "bluetooth" printer is stored as Bluetooth Classic; the service re-labels it BLE on iOS (the only Bluetooth iOS has).
  Future<List<PrinterProfile>> loadMigrating() async {
    final existing = await load();
    if (existing.isNotEmpty) return existing;
    if (await AppPreferences.getString(_migratedKey) == '1') return existing;
    final address = await AppPreferences.getPosPrinterAddress() ?? '';
    await AppPreferences.setString(_migratedKey, '1');
    if (address.isEmpty) return existing;
    final kind = await AppPreferences.getString('pos_printer_kind');
    final paper = int.tryParse(await AppPreferences.getString('pos_printer_paper_mm') ?? '') == 58 ? 58 : 80;
    final profile = PrinterProfile(
      id: legacyReceiptId,
      name: await AppPreferences.getPosPrinterName() ?? 'Receipt printer',
      role: PrinterRole.receipt,
      route: kind == 'network' ? PrinterRoute.network : PrinterRoute.bluetoothClassic,
      address: address,
      widthMm: paper.toDouble(),
      cutter: true,
      drawerKick: (await AppPreferences.getString('pos_printer_drawer_kick')) == '1',
      copies: (int.tryParse(await AppPreferences.getString('pos_printer_copies') ?? '') ?? 1).clamp(1, 5),
    );
    await save([profile]);
    return [profile];
  }
}
