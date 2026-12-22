import 'package:solvexo_pos/app/data/models/pos/online_order_models.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart' show PosAlign;
import 'package:solvexo_pos/utils/tax_document_escpos.dart';

/// L3 — the packing slip of an online order, as [DocLine]s for the printer framework (`ThermalPrinterService.printDocument`), so it prints on
/// the same receipt printer, at the same paper width, as every other document. No prices in the item lines: it is for the person packing.
List<DocLine> packingSlipLines(OnlineOrder o, int cols, {String? storeName, DateTime? printedAt, String? printedBy}) {
  String pad2(int n) => n.toString().padLeft(2, '0');
  String two(String left, String right) {
    final gap = cols - left.length - right.length;
    if (gap >= 1) return '$left${' ' * gap}$right';
    final room = (cols - right.length - 1).clamp(1, cols);
    return '${left.length > room ? left.substring(0, room) : left} $right';
  }

  final when = printedAt ?? DateTime.now();
  final lines = <DocLine>[
    if ((storeName ?? '').isNotEmpty) DocLine(storeName!, align: PosAlign.center, bold: true),
    const DocLine('PACKING SLIP', align: PosAlign.center, bold: true, big: true),
    const DocLine.rule(),
    DocLine('Order ${o.orderNumber}', bold: true),
    DocLine(two(o.typeLabel, '${when.year}-${pad2(when.month)}-${pad2(when.day)} ${pad2(when.hour)}:${pad2(when.minute)}')),
    if ((o.customerName ?? '').isNotEmpty) DocLine('Customer: ${o.customerName}'),
    if ((o.customerPhone ?? '').isNotEmpty) DocLine('Phone: ${o.customerPhone}'),
    if (!o.isPickup && (o.address ?? '').isNotEmpty) DocLine('Deliver to: ${o.address}'),
    if (o.isPickup && (o.pickupLocationName ?? '').isNotEmpty) DocLine('Pickup at: ${o.pickupLocationName}'),
    if ((o.notes ?? '').isNotEmpty) DocLine('Note: ${o.notes}'),
    const DocLine.rule(),
  ];
  var units = 0;
  for (final i in o.items) {
    units += i.qty;
    lines.add(DocLine(two(i.name, 'x${i.qty}'), bold: true));
    if ((i.sku ?? '').isNotEmpty) lines.add(DocLine('  SKU ${i.sku}'));
  }
  lines
    ..add(const DocLine.rule())
    ..add(DocLine(two('Items', '${o.items.length}  Units $units')))
    ..add(DocLine(o.isPaid ? 'PAID' : (o.isPickup ? 'COLLECT PAYMENT AT PICKUP' : 'CASH ON DELIVERY: collect ${o.total.toStringAsFixed(2)} ${o.currency ?? ''}'.trim()), bold: true))
    ..add(const DocLine.blank())
    ..add(DocLine.qr(o.qr))
    ..add(DocLine(o.qr, align: PosAlign.center))
    ..add(DocLine((printedBy ?? '').isNotEmpty ? 'Packed by: ____________  ($printedBy printed)' : 'Packed by: ____________'))
    ..add(const DocLine.blank());
  return lines;
}
