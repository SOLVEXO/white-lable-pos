import 'dart:async';
import 'package:flutter/material.dart';
import 'package:solvexo_pos/app/printing/transport/bluetooth_access.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/network_printer_transport.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/printing/models/printer_preset.dart';
import 'package:solvexo_pos/app/printing/models/label_density.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/ui/label_density_controls.dart';
import 'package:solvexo_pos/app/printing/ui/label_position_controls.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/labels/label_size.dart';
import 'package:solvexo_pos/app/printing/printer_setup.dart';
import 'package:solvexo_pos/app/printing/ui/label_size_picker.dart';
import 'package:solvexo_pos/app/printing/transport/route_availability.dart';
import 'package:solvexo_pos/app/printing/ui/printers_sheet.dart';
import 'package:solvexo_pos/core/design/design.dart';

enum _Step { role, route, find, type, test }

/// Add-printer wizard: role → connection (only routes possible on THIS platform; hidden ones explained) → find the printer → preset or custom →
/// test / auto-detect language / calibrate → save. Nothing is saved until the last step.
enum _BtProblem { denied, blocked, off, timeout, failed }

class AddPrinterWizard extends StatefulWidget {
  const AddPrinterWizard({super.key, required this.service, this.discovery, this.sizeLibrary, this.btAccess = const DeviceBluetoothAccess(), this.btSearchTimeout = const Duration(seconds: 12)});
  final BluetoothAccess btAccess;
  final Duration btSearchTimeout;
  final ThermalPrinterService service;
  final NetworkPrinterDiscovery? discovery;

  /// Tests share one library of saved label sizes; by default the picker makes its own.
  final LabelSizeLibrary? sizeLibrary;

  @override
  State<AddPrinterWizard> createState() => _AddPrinterWizardState();
}

class _AddPrinterWizardState extends State<AddPrinterWizard> {
  _Step _step = _Step.role;
  PrinterRole _role = PrinterRole.receipt;
  PrinterRoute? _route;
  String _address = '';
  String _name = '';
  PrinterPreset? _preset;
  bool _custom = false;
  PrinterLanguage _language = PrinterLanguage.escpos;
  double _widthMm = 80, _heightMm = 0, _gapMm = 2;
  int _dpi = 203;
  PrintMode _mode = PrintMode.native;
  bool _invert = false;
  double _ox = 0, _oy = 0;
  int _direction = 1;
  int _darkness = 8, _speed = 4;

  // find step
  final _host = TextEditingController();
  final _port = TextEditingController(text: '${NetworkPrinterAddress.defaultPort}');
  String? _netError;
  bool _busy = false;
  double _progress = 0;
  List<String>? _found;
  List<PosPrinterOption>? _devices;
  bool _showAllDevices = false;
  _BtProblem? _btProblem;
  late final NetworkPrinterDiscovery _discovery = widget.discovery ?? NetworkPrinterDiscovery();

  // test step
  String? _message;
  bool _messageOk = false;
  List<PrinterLanguage> _probeQueue = [];
  PrinterLanguage? _probing;

  ThermalPrinterService get _svc => widget.service;
  late final PrinterSetup _setup = PrinterSetup(_svc.dispatcher);
  PrintPlatform get _platform => _svc.platform;

  @override
  void dispose() {
    _discovery.cancel();
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  PrinterProfile get _draft => PrinterProfile(
        id: 'draft',
        name: _name.isEmpty ? (_preset?.name ?? 'Printer') : _name,
        role: _role,
        route: _route ?? PrinterRoute.network,
        address: _address,
        language: _language,
        mode: _mode,
        widthMm: _widthMm,
        heightMm: _heightMm,
        dpi: _dpi,
        cutter: _preset?.cutter ?? (_role != PrinterRole.label),
        gapMm: _gapMm,
        headWidthMm: _preset?.headWidthMm ?? LabelSizes.defaultHeadMm,
        mediaAlignment: _preset?.mediaAlignment ?? MediaAlignment.left,
        presetId: _custom ? null : _preset?.id,
        invertImage: _invert,
        darkness: _darkness,
        speed: _speed,
        offsetXmm: _ox,
        offsetYmm: _oy,
        direction: _direction,
      );

  void _go(_Step s) => setState(() {
        _step = s;
        _message = null;
      });

  void _pickPreset(PrinterPreset? pr) {
    _custom = pr == null;
    _preset = pr;
    if (pr != null) {
      _language = pr.language;
      _widthMm = pr.widthMm;
      _heightMm = pr.heightMm;
      _gapMm = pr.gapMm;
      _dpi = pr.dpi;
      _mode = pr.mode;
      _invert = pr.invertImage;
      _darkness = pr.darkness ?? (LabelDensity.of(pr.language)?.defaultValue ?? 8);
      _speed = pr.speed ?? 4;
      _ox = pr.offsetXmm;
      _oy = pr.offsetYmm;
      _direction = 1;
    } else {
      _ox = _oy = 0;
      _direction = 1;
      _invert = false;
      _speed = 4;
      _language = _role == PrinterRole.label ? PrinterLanguage.tspl : PrinterLanguage.escpos;
      _widthMm = _role == PrinterRole.label ? 50 : 80;
      _heightMm = _role == PrinterRole.label ? 30 : 0;
      _gapMm = 2;
      _mode = _role == PrinterRole.label ? PrintMode.raster : PrintMode.native;
      _darkness = LabelDensity.of(_language)?.defaultValue ?? 8;
    }
    _go(_Step.test);
  }

  Future<void> _scan() async {
    setState(() {
      _busy = true;
      _progress = 0;
      _found = null;
    });
    final hosts = await _discovery.scan(onProgress: (d, t) {
      if (mounted) setState(() => _progress = d / t);
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      _found = hosts ?? const [];
    });
  }

  Future<void> _loadDevices() async {
    setState(() {
      _busy = true;
      _devices = null;
      _btProblem = null;
      _showAllDevices = false;
    });
    List<PosPrinterOption> list = const [];
    _BtProblem? problem;
    try {
      final t = _svc.dispatcher.transportFor(_route!);
      if (t == null) {
        problem = _BtProblem.failed;
      } else {
        // 1) the permission: ASK (Android 12+ nearby devices); never silently give an empty list
        final access = await widget.btAccess.request();
        if (access == BtAccess.blocked) {
          problem = _BtProblem.blocked;
        } else if (access == BtAccess.denied) {
          problem = _BtProblem.denied;
        } else if (!await t.bluetoothEnabled) {
          problem = _BtProblem.off;
        } else {
          // 2) never an endless spinner: the search gives up after 12 s and says so
          list = await t.discover().timeout(widget.btSearchTimeout);
        }
      }
    } on TimeoutException {
      problem = _BtProblem.timeout;
    } catch (_) {
      problem = _BtProblem.failed;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _devices = list;
      _btProblem = problem;
    });
  }

  /// Likely printers by name; everything when the user asked, or when nothing looks like a printer (never hide the only choices).
  List<PosPrinterOption> _visibleDevices() {
    final all = _devices ?? const <PosPrinterOption>[];
    if (_showAllDevices) return all;
    final likely = all.where((o) => isLikelyPrinter(o.name)).toList();
    return likely.isEmpty ? all : likely;
  }

  Widget _btProblemCard(_BtProblem pr) {
    final p = context.palette;
    final (title, body) = switch (pr) {
      _BtProblem.denied => ('Bluetooth permission needed', 'To find your printer, allow "Nearby devices" (Bluetooth) for this app. It is only used to list and connect to printers.'),
      _BtProblem.blocked => ('Bluetooth permission is off', 'Allow "Nearby devices" for this app in Settings → Permissions, then come back and search again.'),
      _BtProblem.off => ('Bluetooth is off', 'Turn Bluetooth on in the phone\'s quick settings, then search again.'),
      _BtProblem.timeout => ('The search took too long', 'No answer from Bluetooth after 12 seconds. Make sure the printer is on and paired, then search again.'),
      _BtProblem.failed => ('Could not search for printers', 'Check Bluetooth and the printer, then search again.'),
    };
    return Column(key: const Key('btProblem'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(title.tr, style: context.type.subtitle.copyWith(color: p.textPrimary)),
      const SizedBox(height: Space.s1),
      Text(body.tr, style: context.type.body.copyWith(color: p.textSecondary)),
      const SizedBox(height: Space.s3),
      if (pr == _BtProblem.blocked) AppButton(key: const Key('btOpenSettings'), label: 'Open Settings'.tr, expand: true, onPressed: widget.btAccess.openSettings),
      if (pr == _BtProblem.denied) AppButton(key: const Key('btAllow'), label: 'Allow'.tr, expand: true, onPressed: _loadDevices),
      const SizedBox(height: Space.s2),
    ]);
  }

  void _useNetwork() {
    final parsed = NetworkPrinterAddress.parse(_host.text, _port.text);
    if (parsed.error != null) {
      setState(() => _netError = parsed.error);
      return;
    }
    _address = parsed.address!.id;
    if (_name.isEmpty) _name = 'Printer ${parsed.address!.host}';
    _go(_Step.type);
  }

  void _report(PrintResult r, String ok) => setState(() {
        _messageOk = r.ok;
        _message = r.ok ? ok : r.error;
      });

  Future<void> _test() async {
    setState(() => _busy = true);
    final r = await _setup.testPrint(_draft);
    if (!mounted) return;
    setState(() => _busy = false);
    _report(r, _role == PrinterRole.label ? 'Test label sent. Check the size, the edges and that the barcode is crisp.' : 'Test page sent to the printer.');
  }

  Future<void> _ruler() async {
    setState(() => _busy = true);
    final r = await _setup.printRuler(_draft);
    if (!mounted) return;
    setState(() => _busy = false);
    _report(r, 'Ruler sent. Read the first and last number you can see on the sticker, and where the sticker\'s left edge is on the ruler.');
  }

  Future<void> _startDetect() async {
    _probeQueue = List.of(PrinterSetup.probeOrder(_role));
    await _nextProbe();
  }

  /// Sends the NEXT probe (one short slip/label) and asks which one printed readable text.
  Future<void> _nextProbe() async {
    if (_probeQueue.isEmpty) {
      setState(() {
        _probing = null;
        _messageOk = false;
        _message = 'None of the languages printed readable text. Check the connection and paper, or choose Custom and set the language yourself.';
      });
      return;
    }
    final l = _probeQueue.removeAt(0);
    setState(() {
      _busy = true;
      _probing = l;
    });
    final r = await _setup.sendProbe(_draft, l);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!r.ok) {
        _probing = null;
        _messageOk = false;
        _message = r.error;
      }
    });
  }

  Future<void> _calibrate() async {
    setState(() => _busy = true);
    final r = await _setup.calibrate(_draft);
    if (!mounted) return;
    setState(() => _busy = false);
    _report(r, 'Calibration sent. The printer will feed a few labels to measure the gap.');
  }

  Future<void> _save() async {
    final p = _draft;
    await _svc.saveProfile(PrinterProfile.fromJson({...p.toJson(), 'id': _role == PrinterRole.receipt && _svc.receiptProfile == null ? 'receipt-main' : _svc.newProfileId()})!);
    if (mounted) Get.back();
  }

  Widget _note(String t, {Key? key}) => Text(t, key: key, style: context.type.caption.copyWith(color: context.palette.textSecondary));

  Widget _title(String t) => Padding(padding: const EdgeInsets.only(bottom: Space.s2), child: Text(t, style: context.type.label.copyWith(color: context.palette.textPrimary)));

  Widget _back(_Step to) => TextButton.icon(onPressed: () => _go(to), icon: const Icon(Icons.arrow_back_rounded), label: Text('Back'.tr));

  // ── steps ──────────────────────────────────────────────────────────────────────────────────────────────────────────────

  Widget _roleStep() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title('What will this printer print?'),
        for (final (r, icon, sub) in [
          (PrinterRole.receipt, Icons.receipt_long_rounded, 'Sales receipts, tax documents, day book'),
          (PrinterRole.label, Icons.label_outline_rounded, 'Product and shelf labels with barcodes'),
          (PrinterRole.kitchen, Icons.restaurant_rounded, 'Order tickets (a receipt printer used for the kitchen)'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s2),
            child: AppListRow(
              key: Key('role-${r.name}'),
              icon: icon,
              title: roleLabel(r),
              subtitle: sub,
              onTap: () {
                _role = r;
                _go(_Step.route);
              },
            ),
          ),
      ]);

  Widget _routeStep() {
    final usable = RouteAvailability.usable(_platform);
    final hidden = RouteAvailability.hidden(_platform);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _back(_Step.role),
      _title('How is the printer connected?'),
      for (final i in usable)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s2),
          child: AppListRow(
            key: Key('route-${i.route.name}'),
            icon: switch (i.route) {
              PrinterRoute.network => Icons.wifi_rounded,
              PrinterRoute.systemPrint => Icons.ios_share_rounded,
              PrinterRoute.vendorSdk => Icons.point_of_sale_rounded,
              _ => Icons.bluetooth_rounded,
            },
            title: i.title,
            onTap: () {
              _route = i.route;
              _address = '';
              _devices = null;
              _found = null;
              if (i.route == PrinterRoute.vendorSdk) {
                // a built-in printer needs no searching: there is exactly one, and it is this device's own
                _address = 'builtin';
                _name = i.title;
                _go(_Step.type);
                return;
              }
              _go(_Step.find);
              if (i.route == PrinterRoute.bluetoothClassic || i.route == PrinterRoute.ble) _loadDevices();
            },
          ),
        ),
      if (hidden.isNotEmpty) ...[
        const SizedBox(height: Space.s2),
        _title('Not available on this device'),
        for (final i in hidden) Padding(padding: const EdgeInsets.only(bottom: Space.s1), child: _note('${i.title}: ${i.reason}', key: Key('hidden-${i.route.name}'))),
      ],
    ]);
  }

  Widget _findStep() {
    final p = context.palette;
    switch (_route!) {
      case PrinterRoute.network:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _back(_Step.route),
          _title('Find the printer'),
          _note('The printer and this device must be on the same network.'),
          const SizedBox(height: Space.s2),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 3, child: AppTextField(key: const Key('netHost'), controller: _host, keyboardType: TextInputType.number, onChanged: (_) => setState(() => _netError = null), label: 'IP address'.tr)),
            const SizedBox(width: Space.s2),
            Expanded(flex: 1, child: AppTextField(key: const Key('netPort'), controller: _port, keyboardType: TextInputType.number, label: 'Port'.tr)),
          ]),
          if (_netError != null) Padding(padding: const EdgeInsets.only(top: Space.s1), child: Text(_netError!, style: context.type.caption.copyWith(color: p.dangerFg))),
          const SizedBox(height: Space.s2),
          AppButton(key: const Key('netNext'), label: 'Next'.tr, expand: true, onPressed: _useNetwork),
          Divider(height: Space.s5, color: p.border),
          AppButton(
            key: const Key('netScan'),
            label: _busy ? 'Stop searching'.tr : 'Find printers on this network'.tr,
            variant: AppButtonVariant.secondary,
            icon: _busy ? Icons.stop_rounded : Icons.wifi_find_rounded,
            expand: true,
            onPressed: _busy ? _discovery.cancel : _scan,
          ),
          _note("Best effort: checks this device's own network for port 9100. It can't see other subnets or networks with device isolation — enter the IP instead."),
          if (_busy) Padding(padding: const EdgeInsets.only(top: Space.s2), child: LinearProgressIndicator(value: _progress, color: p.accent, backgroundColor: p.fill)),
          if (_found != null && !_busy)
            _found!.isEmpty
                ? Padding(padding: const EdgeInsets.only(top: Space.s2), child: Text('No printers found. Add it by IP address.'.tr, key: const Key('netNoneFound'), style: context.type.body.copyWith(color: p.textPrimary)))
                : Column(children: [
                    for (final h in _found!)
                      Padding(
                        padding: const EdgeInsets.only(top: Space.s2),
                        child: AppListRow(key: Key('found-$h'), icon: Icons.print_rounded, title: h, subtitle: 'Responds on port 9100'.tr, chevron: false, onTap: () => setState(() {
                              _host.text = h;
                              _netError = null;
                            })),
                      ),
                  ]),
        ]);
      case PrinterRoute.bluetoothClassic:
      case PrinterRoute.ble:
        final ble = _route == PrinterRoute.ble;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _back(_Step.route),
          _title(ble ? 'Nearby Bluetooth LE printers' : 'Paired Bluetooth printers'),
          _note(ble ? 'Turn the printer on and keep it close. Nothing is paired in system settings for BLE.' : "Pair the printer in the device's Bluetooth settings first, then pick it here."),
          const SizedBox(height: Space.s2),
          if (_busy || _devices == null)
            Center(child: Padding(padding: const EdgeInsets.all(Space.s4), child: CircularProgressIndicator(color: p.accent)))
          else if (_btProblem != null)
            _btProblemCard(_btProblem!)
          else if (_devices!.isEmpty)
            Text('No paired printers found. Pair the printer in the phone\'s Bluetooth settings, then search again.'.tr, key: const Key('btNone'), style: context.type.body.copyWith(color: p.textPrimary))
          else ...[
            for (final o in _visibleDevices())
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s2),
                child: AppListRow(
                  key: Key('dev-${o.address}'),
                  icon: Icons.bluetooth_rounded,
                  title: o.name.isEmpty ? o.address : o.name,
                  subtitle: o.address,
                  chevron: false,
                  onTap: () {
                    _address = o.address;
                    _name = o.name;
                    _go(_Step.type);
                  },
                ),
              ),
            if (!_showAllDevices && _devices!.length > _visibleDevices().length)
              AppButton(key: const Key('btShowAll'), label: 'Show all devices (@a0)'.trParams({'a0': '${_devices!.length}'}), variant: AppButtonVariant.ghost, expand: true, onPressed: () => setState(() => _showAllDevices = true)),
          ],
          AppButton(label: 'Search again'.tr, variant: AppButtonVariant.secondary, icon: Icons.refresh_rounded, expand: true, onPressed: _loadDevices),
        ]);
      case PrinterRoute.systemPrint:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _back(_Step.route),
          _title('System print'),
          _note(_platform == PrintPlatform.ios
              ? 'Uses AirPrint: any AirPrint printer on your network. Receipts and labels open as a PDF in the print dialog — no setup here. Raw label printers (TSPL/ZPL) are not AirPrint printers.'
              : "Uses Android's print service (any printer the phone can print to). Receipts and labels open as a PDF in the print dialog — no setup here."),
          const SizedBox(height: Space.s2),
          _note('System print is always available as the fallback when a direct printer fails, so there is nothing to save for it.', key: const Key('systemPrintNote')),
        ]);
      case PrinterRoute.usb:
      case PrinterRoute.vendorSdk:
        return Column(children: [_back(_Step.route), _note(RouteAvailability.of(_route!, _platform).reason ?? '')]);
    }
  }

  Widget _typeStep() {
    final presets = PrinterPresets.forRole(_role);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _back(_Step.find),
      _title('What kind of printer is it?'),
      for (final pr in presets)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s2),
          child: AppListRow(
            key: Key('preset-${pr.id}'),
            icon: Icons.print_outlined,
            title: pr.name,
            subtitle: pr.untested ? 'Not verified on real hardware yet'.tr : pr.note,
            onTap: () => _pickPreset(pr),
          ),
        ),
      AppListRow(key: const Key('preset-custom'), icon: Icons.tune_rounded, title: 'Custom'.tr, subtitle: 'Choose the language, size and resolution yourself'.tr, onTap: () => _pickPreset(null)),
    ]);
  }

  Widget _chips<T>(String label, List<(T, String)> items, T value, ValueChanged<T> onChanged, {String? keyPrefix}) => Padding(
        padding: const EdgeInsets.only(bottom: Space.s2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _note(label),
          Wrap(spacing: Space.s2, children: [
            for (final (v, t) in items) ChoiceChip(key: keyPrefix == null ? null : Key('$keyPrefix-$t'), label: Text(t), selected: v == value, onSelected: (_) => onChanged(v)),
          ]),
        ]),
      );

  Widget _testStep() {
    final p = context.palette;
    final label = _role == PrinterRole.label;
    final detect = _probing != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _back(_Step.type),
      _title('${_draft.name} — ${roleLabel(_role).toLowerCase()} printer'),
      if (_preset?.untested == true) _note('This preset has not been verified on real hardware yet. Print the test and check it.', key: const Key('untestedNote')),
      const SizedBox(height: Space.s2),
      _chips<PrinterLanguage>('Printer language', [for (final l in PrinterLanguage.values) (l, languageLabel(l))], _language, (v) => setState(() {
            _language = v;
            _darkness = LabelDensity.of(v)?.defaultValue ?? _darkness; // each language counts darkness on its own scale
          }), keyPrefix: 'lang'),
      _chips<PrintMode>('Print mode (image mode prints any language correctly, e.g. Urdu; slightly slower)', [(PrintMode.native, _role == PrinterRole.label ? 'Native text · faster, but text may differ from the preview' : 'Native text'), (PrintMode.raster, _role == PrinterRole.label ? 'Image · prints exactly the preview (recommended)' : 'Image (recommended for labels)')], _mode, (v) => setState(() => _mode = v), keyPrefix: 'mode'),
      if (!label) _chips<double>('Paper width', [for (final w in const [58.0, 80.0]) (w, '${mmText(w)} mm')], _widthMm, (v) => setState(() => _widthMm = v), keyPrefix: 'w'),
      if (label)
        LabelSizePicker(
          key: const Key('wizardSizePicker'),
          widthMm: _widthMm,
          heightMm: _heightMm == 0 ? 30 : _heightMm,
          gapMm: _gapMm,
          maxWidthMm: _preset?.headWidthMm ?? LabelSizes.defaultHeadMm,
          library: widget.sizeLibrary,
          onChanged: (s) => setState(() {
            _widthMm = s.widthMm;
            _heightMm = s.heightMm;
            _gapMm = s.gapMm;
          }),
        ),
      _chips<int>('Resolution', const [(203, '203 dpi'), (300, '300 dpi')], _dpi, (v) => setState(() => _dpi = v), keyPrefix: 'dpi'),
      if (label)
        SwitchListTile(
          key: const Key('invertImage'),
          contentPadding: EdgeInsets.zero,
          title: Text('Invert image'.tr),
          subtitle: _note('Turn on if the test label prints white-on-black (or the barcode is inverted).'),
          value: _invert,
          onChanged: (v) => setState(() => _invert = v),
        ),
      if (label && LabelDensity.of(_language) != null) ...[
        LabelDensityControls(
          language: _language,
          darkness: _darkness,
          speed: _speed,
          defaultDarkness: _preset?.darkness ?? LabelDensity.of(_language)!.defaultValue,
          defaultSpeed: _preset?.speed ?? 4,
          onDarkness: (v) => setState(() => _darkness = v),
          onSpeed: (v) => setState(() => _speed = v),
        ),
        const SizedBox(height: Space.s2),
      ],
      if (label) ...[
        LabelPositionControls(language: _language, offsetX: _ox, offsetY: _oy, direction: _direction, onX: (v) => setState(() => _ox = v), onY: (v) => setState(() => _oy = v), onDirection: (v) => setState(() => _direction = v)),
        const SizedBox(height: Space.s2),
      ],
      AppButton(key: const Key('wizardTest'), label: label ? 'Print test label'.tr : 'Print test page'.tr, icon: Icons.print_rounded, variant: AppButtonVariant.secondary, expand: true, onPressed: _busy ? null : _test),
      if (label) ...[
        AppButton(key: const Key('wizardRuler'), label: 'Print ruler (measure where the sticker sits)'.tr, icon: Icons.straighten_rounded, variant: AppButtonVariant.secondary, expand: true, onPressed: _busy ? null : _ruler),
        const SizedBox(height: Space.s2),
      ],
      if (!detect)
        AppButton(key: const Key('wizardDetect'), label: 'Auto-detect language'.tr, icon: Icons.auto_fix_high_rounded, variant: AppButtonVariant.secondary, expand: true, onPressed: _busy ? null : _startDetect)
      else ...[
        Text('Sent a short @a0 test. Did the printer print "@a1"?'.trParams({'a0': languageLabel(_probing!), 'a1': PrinterSetup.probeText(_probing!)}), key: const Key('probeQuestion'), style: context.type.body.copyWith(color: p.textPrimary)),
        const SizedBox(height: Space.s2),
        Row(children: [
          Expanded(
              child: AppButton(key: const Key('probeYes'), label: 'Yes, readable'.tr, onPressed: () => setState(() {
                    _language = _probing!;
                    _probing = null;
                    _messageOk = true;
                    _message = 'Language set to ${languageLabel(_language)}.';
                  }))),
          const SizedBox(width: Space.s2),
          Expanded(child: AppButton(key: const Key('probeNo'), label: 'No / garbage'.tr, variant: AppButtonVariant.secondary, onPressed: _busy ? null : _nextProbe)),
        ]),
        _note('Each test prints one short slip or label only.'),
      ],
      if (label && _language != PrinterLanguage.escpos) ...[
        const SizedBox(height: Space.s2),
        AppButton(key: const Key('wizardCalibrate'), label: 'Calibrate labels'.tr, icon: Icons.straighten_rounded, variant: AppButtonVariant.secondary, expand: true, onPressed: _busy ? null : _calibrate),
        _note('Make sure labels are loaded. The printer feeds a few labels to measure the gap.'),
      ],
      if (_message != null)
        Padding(
          padding: const EdgeInsets.only(top: Space.s2),
          child: Text(_message!, key: const Key('wizardMessage'), style: context.type.body.copyWith(color: _messageOk ? p.successFg : p.dangerFg)),
        ),
      const SizedBox(height: Space.s3),
      AppButton(key: const Key('wizardSave'), label: 'Save printer'.tr, expand: true, onPressed: _busy ? null : _save),
    ]);
  }

  @override
  Widget build(BuildContext context) => AppSheetFrame(
        title: 'Add printer'.tr,
        child: SingleChildScrollView(
          child: switch (_step) {
            _Step.role => _roleStep(),
            _Step.route => _routeStep(),
            _Step.find => _findStep(),
            _Step.type => _typeStep(),
            _Step.test => _testStep(),
          },
        ),
      );
}
