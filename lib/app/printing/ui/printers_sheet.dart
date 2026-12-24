import 'package:flutter/material.dart';
import 'package:solvexo_pos/app/data/terminal/built_in_terminal.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/network_printer_transport.dart';
import 'package:solvexo_pos/app/data/terminal/vendor_sdk.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/printing/models/printer_preset.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/models/label_density.dart';
import 'package:solvexo_pos/app/printing/printer_setup.dart';
import 'package:solvexo_pos/app/printing/ui/add_printer_wizard.dart';
import 'package:solvexo_pos/app/printing/ui/label_density_controls.dart';
import 'package:solvexo_pos/app/printing/ui/label_position_controls.dart';
import 'package:solvexo_pos/app/printing/ui/label_size_picker.dart';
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
  const PrintersSheet({super.key, required this.service, this.discovery, this.canEdit = true, this.identity});

  /// Replaced in tests; the real one asks the device who made it.
  final Future<DeviceIdentity> Function()? identity;
  final ThermalPrinterService service;
  final NetworkPrinterDiscovery? discovery;
  final bool canEdit;

  Future<void> _add(BuildContext context) => Get.bottomSheet(
        AddPrinterWizard(service: service, discovery: discovery),
        backgroundColor: context.palette.surface,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl))),
        isScrollControlled: true,
      );

  Future<void> _settings(BuildContext context, PrinterProfile pr) => Get.bottomSheet(
        PrinterSettingsSheet(service: service, profile: pr),
        backgroundColor: context.palette.surface,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl))),
        isScrollControlled: true,
      );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AppSheetFrame(
      title: 'Printers'.tr,
      child: Obx(() => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (service.profiles.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s3),
                child: Text('No printer is set up on this device yet.'.tr, key: const Key('noPrinters'), style: context.type.body.copyWith(color: p.textPrimary)),
              ),
            for (final pr in service.profiles)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s2),
                child: AppListRow(
                  key: Key('printer-${pr.id}'),
                  icon: pr.isLabel ? Icons.label_outline_rounded : Icons.print_rounded,
                  title: pr.name,
                  subtitle: '${roleLabel(pr.role)} · ${routeLabel(pr.route)} · ${languageLabel(pr.language)}${pr.mode == PrintMode.raster ? ' (image)'.tr : ''}'
                      '${PrinterPresets.byId(pr.presetId)?.untested == true ? ' · not verified on real hardware' : ''}',
                  chevron: false,
                  trailing: canEdit
                      ? Row(mainAxisSize: MainAxisSize.min, children: [
                          if (pr.isLabel && LabelDensity.of(pr.language) != null)
                            IconButton(key: Key('settings-${pr.id}'), tooltip: 'Darkness, speed and test label'.tr, icon: const Icon(Icons.tune_rounded), onPressed: () => _settings(context, pr)),
                          IconButton(
                            key: Key('remove-${pr.id}'),
                            tooltip: 'Remove printer'.tr,
                            icon: Icon(Icons.delete_outline_rounded, color: p.dangerFg),
                            onPressed: () => service.removeProfile(pr.id),
                          ),
                        ])
                      : null,
                ),
              ),
            FutureBuilder<DeviceIdentity>(
              future: (identity ?? DeviceIdentity.read)(),
              builder: (ctx, snap) {
                final v = snap.data == null ? TerminalVendor.none : TerminalDetector.detect(snap.data!);
                if (v == TerminalVendor.none) return const SizedBox.shrink();
                final builtIn = BuiltInTerminal.hasPrinter;
                return Padding(
                  padding: const EdgeInsets.only(top: Space.s2),
                  child: Container(
                    key: const Key('terminalDetected'),
                    padding: const EdgeInsets.all(Space.s3),
                    decoration: BoxDecoration(color: p.accentSoft, borderRadius: Radii.rMd),
                    child: Text((builtIn ? 'Terminal detected: @a0. Add its built-in printer with Add printer → Built-in printer.' : 'Terminal detected: @a0. Its built-in printer needs the maker\'s SDK, which is not installed yet — print over Bluetooth, USB or Wi-Fi for now.').trParams({'a0': v.name.toUpperCase()}), style: context.type.caption.copyWith(color: p.textPrimary)),
                  ),
                );
              },
            ),
            const SizedBox(height: Space.s2),
            AppButton(key: const Key('addPrinter'), label: 'Add printer'.tr, icon: Icons.add_rounded, expand: true, onPressed: canEdit ? () => _add(context) : null),
            if (!canEdit)
              Padding(
                padding: const EdgeInsets.only(top: Space.s2),
                child: Text('Only a manager can change printers.'.tr, style: context.type.caption.copyWith(color: p.textSecondary)),
              ),
          ])),
    );
  }
}

/// Settings of one LABEL printer that is already set up: darkness (in the language's own scale), speed (where the driver sends one) and the
/// polarity switch, with "Print test label" right below so a change can be checked at once. Nothing is saved until Save.
class PrinterSettingsSheet extends StatefulWidget {
  const PrinterSettingsSheet({super.key, required this.service, required this.profile, this.sizeLibrary});
  final ThermalPrinterService service;
  final PrinterProfile profile;

  /// Tests share one library of saved label sizes; by default the picker makes its own.
  final LabelSizeLibrary? sizeLibrary;
  @override
  State<PrinterSettingsSheet> createState() => _PrinterSettingsSheetState();
}

class _PrinterSettingsSheetState extends State<PrinterSettingsSheet> {
  late int _darkness = widget.profile.darkness, _speed = widget.profile.speed;
  late double _wMm = widget.profile.widthMm, _hMm = widget.profile.heightMm == 0 ? 30 : widget.profile.heightMm, _gapMm = widget.profile.gapMm;
  late bool _invert = widget.profile.invertImage;
  late double _ox = widget.profile.offsetXmm, _oy = widget.profile.offsetYmm;
  late int _direction = widget.profile.direction;
  bool _busy = false, _ok = false;
  String? _message;
  late final PrinterSetup _setup = PrinterSetup(widget.service.dispatcher);

  PrinterPreset? get _preset => PrinterPresets.byId(widget.profile.presetId);
  PrinterProfile get _draft => widget.profile.copyWith(darkness: _darkness, speed: _speed, invertImage: _invert, offsetXmm: _ox, offsetYmm: _oy, direction: _direction, widthMm: _wMm, heightMm: _hMm, gapMm: _gapMm);

  Future<void> _test() async {
    setState(() => _busy = true);
    final r = await _setup.testPrint(_draft);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = r.ok;
      _message = r.ok ? 'Test label sent. Check that it is black on white and the barcode is crisp.' : r.error;
    });
  }

  Future<void> _save() async {
    await widget.service.saveProfile(_draft);
    if (mounted) Get.back();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pr = widget.profile;
    return AppSheetFrame(
      title: pr.name,
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          LabelSizePicker(
            key: const Key('settingsSizePicker'),
            widthMm: _wMm,
            heightMm: _hMm,
            gapMm: _gapMm,
            maxWidthMm: pr.headWidthMm,
            library: widget.sizeLibrary,
            onChanged: (s) => setState(() {
              _wMm = s.widthMm;
              _hMm = s.heightMm;
              _gapMm = s.gapMm;
            }),
          ),
          const SizedBox(height: Space.s3),
          LabelDensityControls(
            language: pr.language,
            darkness: _darkness,
            speed: _speed,
            defaultDarkness: _preset?.darkness ?? LabelDensity.of(pr.language)!.defaultValue,
            defaultSpeed: _preset?.speed ?? 4,
            onDarkness: (v) => setState(() => _darkness = v),
            onSpeed: (v) => setState(() => _speed = v),
          ),
          const SizedBox(height: Space.s2),
          LabelPositionControls(language: pr.language, offsetX: _ox, offsetY: _oy, direction: _direction, onX: (v) => setState(() => _ox = v), onY: (v) => setState(() => _oy = v), onDirection: (v) => setState(() => _direction = v)),
          SwitchListTile(
            key: const Key('settingsInvert'),
            contentPadding: EdgeInsets.zero,
            title: Text('Invert image'.tr),
            subtitle: Text('Turn on if the test label prints white-on-black (or the barcode is inverted).'.tr, style: context.type.caption.copyWith(color: p.textSecondary)),
            value: _invert,
            onChanged: (v) => setState(() => _invert = v),
          ),
          AppButton(key: const Key('settingsTest'), label: 'Print test label'.tr, icon: Icons.print_rounded, variant: AppButtonVariant.secondary, expand: true, onPressed: _busy ? null : _test),
          if (_message != null)
            Padding(padding: const EdgeInsets.only(top: Space.s2), child: Text(_message!, key: const Key('settingsMessage'), style: context.type.body.copyWith(color: _ok ? p.successFg : p.dangerFg))),
          const SizedBox(height: Space.s3),
          AppButton(key: const Key('settingsSave'), label: 'Save'.tr, expand: true, onPressed: _busy ? null : _save),
        ]),
      ),
    );
  }
}
