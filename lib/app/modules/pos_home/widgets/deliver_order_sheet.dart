import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/pos_home_controller.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// L3: "Buy in store, ship to customer". Turns the cart into an order in the online fulfilment flow (pickup / local delivery / ship), paid now or on
/// delivery. Online only: the server prices the lines and reserves the stock, so an offline till gets a clear message instead of a half-made order.
class DeliverOrderSheet extends StatefulWidget {
  const DeliverOrderSheet({super.key, required this.c, PosRepository? repository}) : _repo = repository;
  final PosHomeController c;
  final PosRepository? _repo;

  static Future<void> open(BuildContext context, PosHomeController c, {PosRepository? repository}) =>
      showModalBottomSheet<void>(context: context, isScrollControlled: true, useSafeArea: true, builder: (_) => DeliverOrderSheet(c: c, repository: repository));

  @override
  State<DeliverOrderSheet> createState() => _DeliverOrderSheetState();
}

class _DeliverOrderSheetState extends State<DeliverOrderSheet> {
  final name = TextEditingController(), phone = TextEditingController(), address = TextEditingController(), city = TextEditingController(), fee = TextEditingController();
  String type = 'local_delivery';
  String pay = 'cod'; // cod | cash | card
  bool busy = false;
  String? error;
  final String requestId = OnlineOrderSyncService.newRequestId();

  @override
  void dispose() {
    for (final x in [name, phone, address, city, fee]) {
      x.dispose();
    }
    super.dispose();
  }

  Future<void> _send() async {
    final c = widget.c;
    if (c.cartItems.any((i) => i.isCustom || i.variant == null)) return setState(() => error = 'Custom items cannot be delivered. Remove them first.');
    if (name.text.trim().isEmpty || phone.text.trim().isEmpty) return setState(() => error = 'Enter the customer\'s name and phone.');
    if (type != 'pickup' && address.text.trim().isEmpty) return setState(() => error = 'Enter the delivery address.');
    setState(() { busy = true; error = null; });
    final res = await (widget._repo ?? PosRepository()).createOnlineOrder(
      c.storeId.value,
      {
        'type': type,
        'customer': {'name': name.text.trim(), 'phone': phone.text.trim()},
        'address': {'line1': address.text.trim(), 'city': city.text.trim()},
        'deliveryFee': type == 'pickup' ? 0 : (double.tryParse(fee.text.trim()) ?? 0),
        'items': [for (final i in c.cartItems) {'variantId': i.variant!.variantId, 'qty': i.quantity.value}],
        'paid': pay == 'cod' ? null : {'method': pay},
      },
      requestId: requestId,
    );
    if (!mounted) return;
    if (res.success) {
      c.clearSale();
      OnlineOrderSyncService.maybe?.sync();
      Navigator.of(context).pop();
      Get.snackbar('Order created', 'It is in Orders → Online orders.', snackPosition: SnackPosition.BOTTOM);
      return;
    }
    setState(() {
      busy = false;
      error = res.connectivityError ? 'No internet. A delivery order needs the server to price it and reserve the stock. Try again when online.' : (res.message ?? 'Could not create the order.');
    });
  }

  @override
  Widget build(BuildContext context) {
    Widget f(String key, String label, TextEditingController t, {TextInputType? k}) =>
        Padding(padding: const EdgeInsets.only(bottom: Space.s2), child: TextField(key: Key(key), controller: t, keyboardType: k, decoration: InputDecoration(labelText: label)));
    return Padding(
      padding: EdgeInsets.fromLTRB(Space.s4, Space.s4, Space.s4, Space.s4 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Deliver to customer'.tr, style: context.type.title),
          const SizedBox(height: Space.s3),
          SegmentedButton<String>(
            key: const Key('deliverType'),
            segments: [ButtonSegment(value: 'pickup', label: Text('Pickup'.tr)), ButtonSegment(value: 'local_delivery', label: Text('Local'.tr)), ButtonSegment(value: 'ship', label: Text('Ship'.tr))],
            selected: {type},
            onSelectionChanged: (v) => setState(() => type = v.first),
          ),
          const SizedBox(height: Space.s3),
          f('deliverName', 'Customer name', name),
          f('deliverPhone', 'Phone', phone, k: TextInputType.phone),
          if (type != 'pickup') ...[f('deliverAddress', 'Address', address), f('deliverCity', 'City', city), f('deliverFee', 'Delivery fee', fee, k: TextInputType.number)],
          SegmentedButton<String>(
            key: const Key('deliverPay'),
            segments: [ButtonSegment(value: 'cod', label: Text('Pay on delivery'.tr)), ButtonSegment(value: 'cash', label: Text('Cash now'.tr)), ButtonSegment(value: 'card', label: Text('Card now'.tr))],
            selected: {pay},
            onSelectionChanged: (v) => setState(() => pay = v.first),
          ),
          if (error != null) Padding(padding: const EdgeInsets.only(top: Space.s2), child: Text(error!, key: const Key('deliverError'), style: context.type.body.copyWith(color: context.palette.dangerFg))),
          const SizedBox(height: Space.s3),
          AppButton(key: const Key('deliverSubmit'), label: busy ? 'Creating…'.tr : 'Create order'.tr, onPressed: busy ? null : _send),
        ]),
      ),
    );
  }
}
