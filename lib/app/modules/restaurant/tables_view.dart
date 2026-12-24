import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:solvexo_pos/app/data/customer_display/display_transports.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/restaurant/kitchen_feed.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant_service.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/pos_scan_camera_view.dart';
import 'package:solvexo_pos/app/modules/restaurant/kitchen_view.dart';
import 'package:solvexo_pos/app/modules/restaurant/ticket_view.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/utils/money.dart';

String minorText(int m) => Money.format(Money.fromMinor(m));

/// L8 — the floor: tables by floor with what is owed on each, takeaway / delivery tickets, and the kitchen screen menu.
class TablesView extends StatefulWidget {
  const TablesView({super.key, this.service});
  final RestaurantService? service;
  @override
  State<TablesView> createState() => _TablesViewState();
}

class _TablesViewState extends State<TablesView> {
  RestaurantService get svc => widget.service ?? RestaurantService.shared;
  int _floor = 0;

  @override
  void initState() {
    super.initState();
    svc.refreshSetup();
  }

  String _quickLabel(Ticket q) {
    final kind = q.kind == OrderKind.takeaway ? 'Takeaway'.tr : 'Delivery'.tr;
    return '$kind · ${minorText(q.totalMinor)}';
  }

  Future<void> _open(Ticket t) async => Get.to(() => TicketView(ticketId: t.id, service: widget.service));

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return AppPage(
      title: 'Tables'.tr,
      maxWidth: 1000,
      actions: [IconButton(key: const Key('kitchenMenu'), tooltip: 'Kitchen screen'.tr, icon: const Icon(Icons.soup_kitchen_outlined), onPressed: () => KitchenMenuSheet.open(svc))],
      body: Obx(() {
        final setup = svc.setup.value;
        svc.tickets.length; // re-draw when tickets change
        if (!setup.enabled) return EmptyState(icon: Icons.restaurant_outlined, title: 'Restaurant mode is off'.tr, message: 'The owner switches it on in the store settings (web panel).'.tr);
        final floors = setup.floors;
        final floor = floors.isEmpty ? null : floors[_floor.clamp(0, floors.length - 1)];
        final quick = [for (final x in svc.tickets) if (x.tableId == null) x];
        return ListView(padding: const EdgeInsets.all(Space.s4), children: [
          Row(children: [
            Expanded(child: AppButton(key: const Key('newTakeaway'), label: 'Takeaway'.tr, icon: Icons.takeout_dining_outlined, variant: AppButtonVariant.secondary, onPressed: () async => _open(await svc.openQuick(OrderKind.takeaway)))),
            const SizedBox(width: Space.s2),
            Expanded(child: AppButton(key: const Key('newDelivery'), label: 'Delivery'.tr, icon: Icons.delivery_dining_outlined, variant: AppButtonVariant.secondary, onPressed: () async => _open(await svc.openQuick(OrderKind.delivery)))),
          ]),
          if (quick.isNotEmpty) ...[
            const SizedBox(height: Space.s3),
            Text('Open takeaway / delivery'.tr, style: t.label),
            Wrap(spacing: Space.s2, children: [
              for (final q in quick) ActionChip(key: Key('quick_${q.id}'), label: Text(_quickLabel(q)), onPressed: () => _open(q)),
            ]),
          ],
          const SizedBox(height: Space.s4),
          if (floors.length > 1)
            Wrap(spacing: Space.s2, children: [for (var i = 0; i < floors.length; i++) ChoiceChip(key: Key('floor_$i'), label: Text(floors[i].name), selected: i == _floor, onSelected: (_) => setState(() => _floor = i))]),
          if (floor == null) Padding(padding: const EdgeInsets.all(Space.s4), child: Text('No tables set up yet.'.tr, style: t.body.copyWith(color: p.textSecondary))),
          if (floor != null)
            Wrap(spacing: Space.s3, runSpacing: Space.s3, children: [
              for (final tb in floor.tables) _TableCard(table: tb, tickets: svc.onTable(tb.id), onTap: () async => _open(await svc.openTable(tb.id))),
            ]),
        ]);
      }),
    );
  }
}

class _TableCard extends StatelessWidget {
  const _TableCard({required this.table, required this.tickets, required this.onTap});
  final RestTable table;
  final List<Ticket> tickets;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final busy = tickets.any((x) => !x.isEmpty);
    final total = tickets.fold<int>(0, (s, x) => s + x.totalMinor);
    return SizedBox(
      width: 140,
      child: AppCard(
        key: Key('table_${table.id}'),
        onTap: onTap,
        color: busy ? p.accentSoft : null,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(table.name, style: context.type.title),
          Text('${table.seats} ${'seats'.tr}', style: context.type.caption.copyWith(color: p.textSecondary)),
          const SizedBox(height: Space.s2),
          Text(busy ? minorText(total) : 'Free'.tr, key: Key('tableTotal_${table.id}'), style: context.type.label),
          if (tickets.length > 1) Text('${tickets.length} ${'bills'.tr}', style: context.type.caption),
        ]),
      ),
    );
  }
}

/// Kitchen screen menu: open it here, pair a kitchen tablet, or turn this device into one.
class KitchenMenuSheet extends StatefulWidget {
  const KitchenMenuSheet({super.key, required this.service});
  final RestaurantService service;
  static Future<void> open(RestaurantService s) => AppBottomSheet.showGet<void>(KitchenMenuSheet(service: s), title: 'Kitchen screen'.tr);
  @override
  State<KitchenMenuSheet> createState() => _KitchenMenuSheetState();
}

class _KitchenMenuSheetState extends State<KitchenMenuSheet> {
  final _input = TextEditingController();
  String? _error;
  RestaurantService get svc => widget.service;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final raw = await Get.to<String?>(() => PosScanCameraView(title: 'Scan the kitchen QR'.tr));
    if (raw != null) setState(() => _input.text = raw);
  }

  Future<void> _useDevice() async {
    final p = DisplayPairing.parse(_input.text);
    if (p == null) {
      setState(() => _error = 'Enter the 6-digit code, or scan the QR shown on the till.'.tr);
      return;
    }
    final sid = (await AppPreferences.getStoreId()) ?? '';
    final repo = PosRepository();
    final lan = p.host != null && p.port != null ? LanDisplayClient(host: p.host!, port: p.port!) : null;
    final relay = RelayDisplayTransport(put: (pair, s) => repo.publishDisplay(sid, pair, s), get: (pair, since) => repo.pollDisplay(sid, pair, since));
    final feed = RemoteKitchenFeed(incoming: CompositeDisplayTransport([?lan, relay]), code: p.code, lan: lan, sendRelay: (back, m) => repo.publishDisplay(sid, back, m));
    Get.back();
    Get.to(() => KitchenDisplayView(feed: feed, setup: svc.setup.value));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.type;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppButton(key: const Key('openKitchenHere'), label: 'Show the kitchen screen on this device'.tr, icon: Icons.soup_kitchen_outlined, onPressed: () {
        Get.back();
        Get.to(() => KitchenDisplayView(feed: LocalKitchenFeed(svc), setup: svc.setup.value));
      }),
      const SizedBox(height: Space.s3),
      Obx(() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SwitchListTile.adaptive(key: const Key('kitchenPairSwitch'), contentPadding: EdgeInsets.zero, title: Text('Send orders to a kitchen tablet'.tr), value: svc.kitchenOn.value, onChanged: (v) => svc.setKitchenPairing(v)),
            if (svc.kitchenOn.value) ...[
              Text(svc.kitchenCode, key: const Key('kitchenCode'), style: t.display.copyWith(letterSpacing: 4)),
              Center(child: QrImageView(key: const Key('kitchenQr'), data: svc.kitchenPairingUri, size: 160, backgroundColor: context.palette.qrLight)),
            ],
          ])),
      const Divider(),
      Text('Use this device as a kitchen tablet'.tr, style: t.label),
      TextField(key: const Key('kitchenInput'), controller: _input, decoration: InputDecoration(labelText: 'Pairing code or scanned link'.tr, errorText: _error)),
      const SizedBox(height: Space.s2),
      Row(children: [
        Expanded(child: AppButton(label: 'Scan QR'.tr, icon: Icons.qr_code_scanner_rounded, variant: AppButtonVariant.secondary, onPressed: _scan)),
        const SizedBox(width: Space.s2),
        Expanded(child: AppButton(key: const Key('kitchenStart'), label: 'Start'.tr, onPressed: _useDevice)),
      ]),
    ]);
  }
}
