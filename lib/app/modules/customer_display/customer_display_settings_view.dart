import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:solvexo_pos/app/data/customer_display/customer_display.dart' show DisplayTransport;
import 'package:solvexo_pos/app/data/customer_display/customer_display_service.dart';
import 'package:solvexo_pos/app/data/customer_display/display_transports.dart';
import 'package:solvexo_pos/app/modules/customer_display/customer_display_view.dart';
import 'package:solvexo_pos/app/modules/pos/views/pos_hub_widgets.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/pos_scan_camera_view.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// Settings → Customer display. Two halves: THIS till shows a pairing code + QR for a second screen, or THIS device becomes the second screen.
class CustomerDisplaySettingsView extends StatefulWidget {
  const CustomerDisplaySettingsView({super.key, this.service, this.scan, this.transport});
  final CustomerDisplayService? service;

  /// Replaced in tests (the real one talks to the till over Wi-Fi / the server).
  final DisplayTransport? transport;

  /// Replaced in tests (the real one opens the camera).
  final Future<String?> Function()? scan;
  @override
  State<CustomerDisplaySettingsView> createState() => _CustomerDisplaySettingsViewState();
}

class _CustomerDisplaySettingsViewState extends State<CustomerDisplaySettingsView> {
  CustomerDisplayService get svc => widget.service ?? CustomerDisplayService.shared;
  final _input = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final raw = await (widget.scan ?? () async => await Get.to<String?>(() => PosScanCameraView(title: 'Scan the pairing QR'.tr)))();
    if (raw != null) setState(() => _input.text = raw);
  }

  void _open() {
    final p = DisplayPairing.parse(_input.text);
    if (p == null) {
      setState(() => _error = 'Enter the 6-digit code, or scan the QR shown on the till.'.tr);
      return;
    }
    setState(() => _error = null);
    Get.to(() => CustomerDisplayView(pairing: p, transport: widget.transport));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return HubScaffold(
      title: 'Customer display'.tr,
      listKey: const Key('displayList'),
      children: [
        HubSection('Show the sale on a second screen'.tr, [
          Obx(() => Padding(
                padding: const EdgeInsets.all(Space.s3),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SwitchListTile.adaptive(key: const Key('displayEnable'), contentPadding: EdgeInsets.zero, title: Text('Customer display on this till'.tr), value: svc.enabled.value, onChanged: (v) => svc.setEnabled(v)),
                  if (svc.enabled.value) ...[
                    Text('Pairing code'.tr, style: t.caption.copyWith(color: p.textSecondary)),
                    Text(svc.code.value, key: const Key('displayCode'), style: t.display.copyWith(letterSpacing: 4)),
                    const SizedBox(height: Space.s3),
                    Center(child: QrImageView(key: const Key('displayPairQr'), data: svc.pairing.uri, size: 180, backgroundColor: context.palette.qrLight)),
                    const SizedBox(height: Space.s2),
                    Text(
                      svc.lanHost.value == null ? 'No Wi-Fi address found: the second screen will connect through the internet.'.tr : 'On this Wi-Fi: @a0'.trParams({'a0': '${svc.lanHost.value}:${svc.lanPort.value}'}),
                      style: t.caption.copyWith(color: p.textSecondary),
                    ),
                    if (svc.secondScreen.value) Text('This device has a built-in second screen: it shows the sale now.'.tr, key: const Key('displayBuiltIn'), style: t.caption.copyWith(color: p.textSecondary)),
                    Text('Screens connected on Wi-Fi: @a0'.trParams({'a0': '${svc.viewers.value}'}), key: const Key('displayViewers'), style: t.caption.copyWith(color: p.textSecondary)),
                    const SizedBox(height: Space.s2),
                    AppButton(key: const Key('displayNewCode'), label: 'New code'.tr, variant: AppButtonVariant.secondary, onPressed: svc.newCode),
                  ],
                ]),
              )),
        ]),
        HubSection('Use this device as the customer screen'.tr, [
          Padding(
            padding: const EdgeInsets.all(Space.s3),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(key: const Key('displayInput'), controller: _input, decoration: InputDecoration(labelText: 'Pairing code or scanned link'.tr, errorText: _error)),
              const SizedBox(height: Space.s2),
              Row(children: [
                Expanded(child: AppButton(key: const Key('displayScan'), label: 'Scan QR'.tr, icon: Icons.qr_code_scanner_rounded, variant: AppButtonVariant.secondary, onPressed: _scan)),
                const SizedBox(width: Space.s2),
                Expanded(child: AppButton(key: const Key('displayStart'), label: 'Start'.tr, onPressed: _open)),
              ]),
              const SizedBox(height: Space.s2),
              Text('Long-press the screen to leave the customer view.'.tr, style: t.caption.copyWith(color: p.textSecondary)),
            ]),
          ),
        ]),
      ],
    );
  }
}
