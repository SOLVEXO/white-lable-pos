import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/network_printer_transport.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/printing/models/printer_preset.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/ui/add_printer_wizard.dart';
import 'package:solvexo_pos/core/design/design.dart';

String roleLabel(PrinterRole r) => switch (r) { PrinterRole.receipt => 'Receipt', PrinterRole.label => 'Label', PrinterRole.kitchen => 'Kitchen' };

String routeLabel(PrinterRoute r) => switch (r) {
      PrinterRoute.network => 'Wi-Fi / LAN',
      PrinterRoute.bluetoothClassic => 'Bluetooth',
      PrinterRoute.ble => 'Bluetooth LE',
      PrinterRoute.usb => 'USB',
      PrinterRoute.systemPrint => 'System print',
      PrinterRoute.vendorSdk => 'Built-in',
    };

String languageLabel(PrinterLanguage l) => switch (l) { PrinterLanguage.escpos => 'ESC/POS', PrinterLanguage.tspl => 'TSPL', PrinterLanguage.zpl => 'ZPL', PrinterLanguage.cpcl => 'CPCL' };

/// Settings → Printers: every printer set up on this device (receipt, label, kitchen), add / test / remove.
class PrintersSheet extends StatelessWidget {
  const PrintersSheet({super.key, required this.service, this.discovery, this.canEdit = true});
  final ThermalPrinterService service;
  final NetworkPrinterDiscovery? discovery;
  final bool canEdit;

  Future<void> _add(BuildContext context) => Get.bottomSheet(
        AddPrinterWizard(service: service, discovery: discovery),
        backgroundColor: context.palette.surface,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl))),
        isScrollControlled: true,
      );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AppSheetFrame(
      title: 'Printers',
      child: Obx(() => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (service.profiles.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s3),
                child: Text('No printer is set up on this device yet.', key: const Key('noPrinters'), style: context.type.body.copyWith(color: p.textPrimary)),
              ),
            for (final pr in service.profiles)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s2),
                child: AppListRow(
                  key: Key('printer-${pr.id}'),
                  icon: pr.isLabel ? Icons.label_outline_rounded : Icons.print_rounded,
                  title: pr.name,
                  subtitle: '${roleLabel(pr.role)} · ${routeLabel(pr.route)} · ${languageLabel(pr.language)}${pr.mode == PrintMode.raster ? ' (image)' : ''}'
                      '${PrinterPresets.byId(pr.presetId)?.untested == true ? ' · not verified on real hardware' : ''}',
                  chevron: false,
                  trailing: canEdit
                      ? IconButton(
                          key: Key('remove-${pr.id}'),
                          tooltip: 'Remove printer',
                          icon: Icon(Icons.delete_outline_rounded, color: p.dangerFg),
                          onPressed: () => service.removeProfile(pr.id),
                        )
                      : null,
                ),
              ),
            const SizedBox(height: Space.s2),
            AppButton(key: const Key('addPrinter'), label: 'Add printer', icon: Icons.add_rounded, expand: true, onPressed: canEdit ? () => _add(context) : null),
            if (!canEdit)
              Padding(
                padding: const EdgeInsets.only(top: Space.s2),
                child: Text('Only a manager can change printers.', style: context.type.caption.copyWith(color: p.textSecondary)),
              ),
          ])),
    );
  }
}
