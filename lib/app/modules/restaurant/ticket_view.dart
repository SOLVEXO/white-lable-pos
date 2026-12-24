import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';
import 'package:solvexo_pos/app/components/reason_picker_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/manager_approval_sheet.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant_service.dart';
import 'package:solvexo_pos/app/modules/pos/controllers/pos_bottom_nav_controller.dart';
import 'package:solvexo_pos/app/modules/pos/views/pos_home_tab_view.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/pos_home_controller.dart';
import 'package:solvexo_pos/app/modules/restaurant/tables_view.dart' show minorText;
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/money.dart';

/// Hands a ticket to the normal Sell screen: its lines become the cart, the cashier charges as usual, and the ticket closes when the sale
/// completes (see [watchPaidTicket]). Lines whose product left the catalogue are reported, not silently dropped.
Future<bool> chargeTicket(Ticket t, RestaurantService svc, PosHomeController c) async {
  if (c.hasItems) {
    CustomAppSnackbar.warning('Finish or clear the sale on the Sell screen first.'.tr);
    return false;
  }
  var missing = 0;
  for (final l in t.lines) {
    final p = l.productId == null ? null : c.productById(l.productId!);
    final v = p == null ? null : (p.variants.where((x) => x.variantId == l.variantId).firstOrNull ?? p.defaultVariant);
    if (p == null || v == null) {
      missing++;
      continue;
    }
    c.addToCart(p, v);
    final item = c.cartItems.isEmpty ? null : c.cartItems.last;
    if (item != null && item.product.productId == p.productId) item.quantity.value = l.qty;
  }
  if (missing > 0) CustomAppSnackbar.warning('@a0 item(s) are no longer in the catalogue and were left off.'.trParams({'a0': '$missing'}));
  if (!c.hasItems) return false;
  svc.payingTicketId.value = t.id;
  _watchPaid(svc, c);
  return true;
}

Worker? _paidWorker;
void _watchPaid(RestaurantService svc, PosHomeController c) {
  _paidWorker?.dispose();
  final before = c.lastSale.value;
  _paidWorker = ever(c.lastSale, (sale) async {
    if (sale != null && sale != before && svc.payingTicketId.value != null) {
      final id = svc.payingTicketId.value!;
      svc.payingTicketId.value = null;
      await svc.close(id);
      _paidWorker?.dispose();
      _paidWorker = null;
    }
  });
}

class TicketView extends StatefulWidget {
  const TicketView({super.key, required this.ticketId, this.service, this.controller});
  final String ticketId;
  final RestaurantService? service;
  final PosHomeController? controller;

  /// Tests answer the manager's approval here (the real one is the PIN sheet).
  @visibleForTesting
  static Future<String?> Function(String reason)? approvalOverride;

  @override
  State<TicketView> createState() => _TicketViewState();
}

class _TicketViewState extends State<TicketView> {
  RestaurantService get svc => widget.service ?? RestaurantService.shared;
  PosHomeController? get c => widget.controller ?? (Get.isRegistered<PosHomeController>() ? Get.find<PosHomeController>() : null);
  String _search = '';

  String _where(Ticket t) => t.tableId == null ? (t.kind == OrderKind.takeaway ? 'Takeaway'.tr : 'Delivery'.tr) : '${'Table'.tr} ${svc.setup.value.table(t.tableId!)?.name ?? t.tableId}';

  Future<void> _send(Ticket t, {int upTo = 99}) async {
    final problems = await svc.sendToKitchen(t.id, upToCourse: upTo);
    if (!mounted) return;
    if (problems.isEmpty) {
      CustomAppSnackbar.success('Sent to the kitchen.'.tr);
    } else {
      CustomAppSnackbar.warning('${'Sent, but a kitchen printer failed:'.tr} ${problems.join('; ')}');
    }
  }

  Future<void> _splitSheet(Ticket t, TicketLine l) async {
    var qty = 1;
    await AppBottomSheet.showGet<void>(StatefulBuilder(builder: (ctx, set) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        Text('${l.name} × ${l.qty}'),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: qty > 1 ? () => set(() => qty--) : null),
          Text('$qty', key: const Key('splitQty'), style: Theme.of(ctx).textTheme.headlineSmall),
          IconButton(key: const Key('splitPlus'), icon: const Icon(Icons.add_circle_outline), onPressed: qty < l.qty ? () => set(() => qty++) : null),
        ]),
        AppButton(key: const Key('splitConfirm'), label: 'Move to a new bill'.tr, onPressed: () async {
          Get.back();
          await svc.split(t.id, l.id, qty);
          if (mounted) CustomAppSnackbar.success('Moved to a new bill on the same table.'.tr);
        }),
      ]);
    }), title: 'Split'.tr);
  }

  Future<void> _mergeSheet(Ticket t) async {
    final others = [for (final x in svc.tickets) if (x.id != t.id) x];
    if (others.isEmpty) {
      CustomAppSnackbar.warning('There is no other open bill to merge with.'.tr);
      return;
    }
    await AppBottomSheet.showGet<void>(Column(mainAxisSize: MainAxisSize.min, children: [
      for (final o in others)
        ListTile(key: Key('mergeWith_${o.id}'), title: Text(_where(o)), subtitle: Text(minorText(o.totalMinor)), onTap: () async {
          Get.back();
          await svc.merge(t.id, o.id);
        }),
    ]), title: 'Merge with…'.tr);
  }

  Future<void> _moveSheet(Ticket t) async {
    await AppBottomSheet.showGet<void>(Wrap(spacing: Space.s2, runSpacing: Space.s2, children: [
      for (final f in svc.setup.value.floors)
        for (final tb in f.tables)
          ActionChip(key: Key('moveTo_${tb.id}'), label: Text('${f.name} · ${tb.name}'), onPressed: () async {
            Get.back();
            final err = await svc.moveTable(t.id, tb.id);
            if (err != null) CustomAppSnackbar.warning(err);
          }),
    ]), title: 'Move to table…'.tr);
  }

  /// FIX-4: void units the kitchen already has — how many, a manager's approval, a reason; then a VOID slip goes to the station.
  Future<void> _voidFlow(Ticket t, TicketLine l) async {
    var n = 1;
    if (l.sentQty > 1) {
      final picked = await AppBottomSheet.showGet<int>(StatefulBuilder(builder: (ctx, set) {
        return Column(mainAxisSize: MainAxisSize.min, children: [
          Wrap(spacing: Space.s2, children: [for (var i = 1; i <= l.sentQty; i++) ChoiceChip(key: Key('voidQty_$i'), label: Text('$i'), selected: n == i, onSelected: (_) => set(() => n = i))]),
          const SizedBox(height: Space.s2),
          AppButton(key: const Key('voidQtyOk'), label: 'Continue'.tr, onPressed: () => Get.back(result: n)),
        ]);
      }), title: 'How many to void?'.tr);
      if (picked == null) return;
      n = picked;
    }
    final why = await ReasonPicker.ask(PosReasonKind.voidSale);
    if (why == null) return;
    final reason = 'Void @a0 × @a1 already sent to the kitchen'.trParams({'a0': '$n', 'a1': l.name});
    final token = TicketView.approvalOverride != null ? await TicketView.approvalOverride!(reason) : await ManagerApproval.request(reason: reason);
    if (token == null || token.isEmpty) return;
    final problems = await svc.voidSent(t.id, l.id, n, reasonCode: why.code, reason: why.note, approverToken: token);
    if (problems == null) {
      CustomAppSnackbar.warning('Nothing to void.'.tr);
    } else if (problems.isNotEmpty) {
      CustomAppSnackbar.warning('The void is on the kitchen screen, but the slip did not print: @a0'.trParams({'a0': problems.join(', ')}));
    } else {
      CustomAppSnackbar.success('Voided — the kitchen has been told.'.tr);
    }
  }

  Future<void> _noteSheet(Ticket t, TicketLine l) async {
    final ctl = TextEditingController(text: l.note ?? '');
    await AppBottomSheet.showGet<void>(Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(key: const Key('lineNote'), controller: ctl, decoration: InputDecoration(labelText: 'Note for the kitchen'.tr)),
      const SizedBox(height: Space.s2),
      AppButton(key: const Key('lineNoteSave'), label: 'Save'.tr, onPressed: () async {
        Get.back();
        await svc.setNote(t.id, l.id, ctl.text);
      }),
    ]), title: l.name);
    ctl.dispose();
  }

  Future<void> _addSheet(Ticket t) async {
    final ctl = c;
    if (ctl == null) return;
    await AppBottomSheet.showGet<void>(StatefulBuilder(builder: (ctx, set) {
      final q = _search.trim().toLowerCase();
      final list = [for (final p in ctl.allProducts) if (q.isEmpty || p.name.toLowerCase().contains(q)) p].take(30).toList();
      return Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('itemSearch'), decoration: InputDecoration(labelText: 'Search the menu'.tr, prefixIcon: const Icon(Icons.search)), onChanged: (v) => set(() => _search = v)),
        for (final p in list)
          ListTile(
            key: Key('menuItem_${p.productId}'),
            dense: true,
            title: Text(p.name),
            trailing: Text(Money.format(p.defaultVariant?.price ?? 0)),
            onTap: () => _addProduct(t, p),
          ),
      ]);
    }), title: 'Add items'.tr);
  }

  Future<void> _addProduct(Ticket t, PosProductModel p) async {
    final v = p.defaultVariant;
    if (v == null) return;
    await svc.addLine(t.id, productId: p.productId, variantId: v.variantId, name: p.name, unitMinor: Money.toMinor(v.price), categoryId: p.categoryId.isEmpty ? null : p.categoryId);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tx = context.type;
    return Obx(() {
      final t = svc.byId(widget.ticketId);
      if (t == null) return AppPage(title: 'Bill'.tr, body: EmptyState(icon: Icons.check_circle_outline, title: 'This bill is closed.'.tr, message: ''));
      final courses = svc.setup.value.courses;
      final unsent = t.lines.any((l) => l.unsentQty > 0);
      return AppPage(
        title: _where(t),
        maxWidth: 800,
        bottom: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('Total'.tr, style: tx.title), Text(minorText(t.totalMinor), key: const Key('ticketTotal'), style: tx.title)]),
          const SizedBox(height: Space.s2),
          Row(children: [
            Expanded(child: AppButton(key: const Key('sendKitchen'), label: 'Send to kitchen'.tr, icon: Icons.soup_kitchen_outlined, variant: AppButtonVariant.secondary, onPressed: unsent ? () => _send(t) : null)),
            const SizedBox(width: Space.s2),
            Expanded(
              child: AppButton(key: const Key('chargeTicket'), label: 'Charge'.tr, onPressed: t.isEmpty
                  ? null
                  : () async {
                      final ctl = c;
                      if (ctl == null) return;
                      if (await chargeTicket(t, svc, ctl)) {
                        Get.until((r) => r.isFirst);
                        PosHomeTabView.goTab(PosBottomNavController.saleTab);
                      }
                    }),
            ),
          ]),
        ]),
        body: ListView(padding: const EdgeInsets.all(Space.s4), children: [
          Wrap(spacing: Space.s2, children: [
            ActionChip(key: const Key('addItems'), avatar: const Icon(Icons.add, size: 18), label: Text('Add items'.tr), onPressed: () => _addSheet(t)),
            ActionChip(key: const Key('mergeBills'), avatar: const Icon(Icons.call_merge, size: 18), label: Text('Merge'.tr), onPressed: () => _mergeSheet(t)),
            if (t.tableId != null) ActionChip(key: const Key('moveTable'), avatar: const Icon(Icons.table_restaurant_outlined, size: 18), label: Text('Move table'.tr), onPressed: () => _moveSheet(t)),
            if (courses.length > 1)
              for (var i = 0; i < courses.length; i++)
                if (t.lines.any((l) => l.course == i && l.unsentQty > 0)) ActionChip(key: Key('fireCourse_$i'), label: Text('${'Send'.tr} ${courses[i]}'), onPressed: () => _send(t, upTo: i)),
          ]),
          if (t.isEmpty) Padding(padding: const EdgeInsets.all(Space.s5), child: Center(child: Text('Nothing on this bill yet.'.tr, style: tx.body.copyWith(color: p.textSecondary)))),
          for (final l in t.lines)
            AppCard(
              key: Key('line_${l.id}'),
              padding: const EdgeInsets.all(Space.s3),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(l.name, style: tx.title)),
                  Text(minorText(l.totalMinor), style: tx.label),
                ]),
                Row(children: [
                  IconButton(key: Key('minus_${l.id}'), icon: const Icon(Icons.remove_circle_outline), onPressed: () async {
                    final err = await svc.setQty(t.id, l.id, l.qty - 1);
                    if (err != null) CustomAppSnackbar.warning(err);
                  }),
                  Text('${l.qty}', key: Key('qty_${l.id}'), style: tx.title),
                  IconButton(key: Key('plus_${l.id}'), icon: const Icon(Icons.add_circle_outline), onPressed: () => svc.setQty(t.id, l.id, l.qty + 1)),
                  const Spacer(),
                  if (l.sentQty > 0) Chip(key: Key('sent_${l.id}'), label: Text(l.sentQty >= l.qty ? 'Sent'.tr : '${'Sent'.tr} ${l.sentQty}/${l.qty}')),
                ]),
                Wrap(spacing: Space.s2, children: [
                  if (courses.length > 1)
                    for (var i = 0; i < courses.length; i++) ChoiceChip(key: Key('course_${l.id}_$i'), label: Text(courses[i]), selected: l.course == i, onSelected: l.sentQty > 0 ? null : (_) => svc.setCourse(t.id, l.id, i)),
                  if (l.sentQty > 0) ActionChip(key: Key('void_${l.id}'), avatar: const Icon(Icons.block, size: 18), label: Text('Void'.tr), onPressed: () => _voidFlow(t, l)),
                  ActionChip(key: Key('note_${l.id}'), avatar: const Icon(Icons.edit_note, size: 18), label: Text((l.note ?? '').isEmpty ? 'Note'.tr : l.note!), onPressed: () => _noteSheet(t, l)),
                  if (l.qty > 0 && t.lines.isNotEmpty) ActionChip(key: Key('split_${l.id}'), avatar: const Icon(Icons.call_split, size: 18), label: Text('Split'.tr), onPressed: () => _splitSheet(t, l)),
                ]),
              ]),
            ),
        ]),
      );
    });
  }
}
