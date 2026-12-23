/// L3 — an online (storefront or till-created) order as the till sees it. Mirrors `GET api/pos/online-orders`.
class OnlineOrderItem {
  const OnlineOrderItem({required this.itemId, required this.name, required this.qty, required this.price, required this.total, this.sku, this.variantId, this.returnedQty = 0});
  final String itemId, name;
  final String? sku, variantId;
  final int qty, returnedQty;
  final double price, total;

  int get returnable => qty - returnedQty;

  factory OnlineOrderItem.fromJson(Map<String, dynamic> j) => OnlineOrderItem(
    itemId: '${j['itemId']}',
    name: '${j['name'] ?? ''}',
    sku: j['sku'] as String?,
    variantId: j['variantId'] as String?,
    qty: (j['qty'] as num?)?.toInt() ?? 0,
    returnedQty: (j['returnedQty'] as num?)?.toInt() ?? 0,
    price: (j['price'] as num?)?.toDouble() ?? 0,
    total: (j['total'] as num?)?.toDouble() ?? 0,
  );

  Map<String, dynamic> toJson() => {'itemId': itemId, 'name': name, 'sku': sku, 'variantId': variantId, 'qty': qty, 'returnedQty': returnedQty, 'price': price, 'total': total};
}

/// Courier details of a shipped order: which courier, tracking number, when, and who shipped it.
class ShippingInfo {
  const ShippingInfo({this.carrier, this.trackingNumber, this.trackingUrl, this.shippedAt, this.shippedBy});
  final String? carrier, trackingNumber, trackingUrl, shippedBy;
  final DateTime? shippedAt;

  static ShippingInfo? fromJson(dynamic j) {
    if (j is! Map) return null;
    return ShippingInfo(
      carrier: j['carrier'] as String?,
      trackingNumber: j['trackingNumber'] as String?,
      trackingUrl: j['trackingUrl'] as String?,
      shippedBy: j['shippedBy'] as String?,
      shippedAt: DateTime.tryParse('${j['shippedAt']}'),
    );
  }

  Map<String, dynamic> toJson() => {'carrier': carrier, 'trackingNumber': trackingNumber, 'trackingUrl': trackingUrl, 'shippedBy': shippedBy, 'shippedAt': shippedAt?.toUtc().toIso8601String()};
}

enum OnlineStage { newOrder, preparing, ready, outForDelivery, handedOver, delivered, cancelled }

extension OnlineStageX on OnlineStage {
  /// the server's word
  String get wire => switch (this) {
    OnlineStage.newOrder => 'new',
    OnlineStage.preparing => 'preparing',
    OnlineStage.ready => 'ready',
    OnlineStage.outForDelivery => 'out_for_delivery',
    OnlineStage.handedOver => 'handed_over',
    OnlineStage.delivered => 'delivered',
    OnlineStage.cancelled => 'cancelled',
  };

  String get label => switch (this) {
    OnlineStage.newOrder => 'New',
    OnlineStage.preparing => 'Preparing',
    OnlineStage.ready => 'Ready',
    OnlineStage.outForDelivery => 'Out for delivery',
    OnlineStage.handedOver => 'Handed over',
    OnlineStage.delivered => 'Delivered',
    OnlineStage.cancelled => 'Cancelled',
  };

  bool get isFinished => this == OnlineStage.handedOver || this == OnlineStage.delivered || this == OnlineStage.cancelled;

  static OnlineStage parse(String? s) => OnlineStage.values.firstWhere((x) => x.wire == s, orElse: () => OnlineStage.newOrder);
}

class OnlineOrder {
  const OnlineOrder({
    required this.id,
    required this.orderNumber,
    required this.type,
    required this.stage,
    required this.items,
    required this.total,
    required this.isPaid,
    required this.updatedAt,
    this.customerName,
    this.customerPhone,
    this.address,
    this.pickupLocationName,
    this.currency,
    this.subtotal = 0,
    this.shippingFee = 0,
    this.tax = 0,
    this.paymentType,
    this.notes,
    this.createdAt,
    this.locationId,
    this.queuedStage,
    this.shipping,
  });

  final String id, orderNumber;

  /// `pickup` | `local_delivery` | `ship`
  final String type;
  final OnlineStage stage;
  final List<OnlineOrderItem> items;
  final double total, subtotal, shippingFee, tax;
  final bool isPaid;
  final DateTime updatedAt;
  final DateTime? createdAt;
  final String? customerName, customerPhone, address, pickupLocationName, currency, paymentType, notes, locationId;

  /// set by the till while a stage change made offline waits to be sent (shown as "waiting to sync")
  final OnlineStage? queuedStage;

  /// courier / tracking number / shipped time / who shipped (null before the order ships)
  final ShippingInfo? shipping;

  String get qr => 'SVXO:$orderNumber';
  bool get isPickup => type == 'pickup';
  bool get isLocalDelivery => type == 'local_delivery';
  String get typeLabel => switch (type) { 'pickup' => 'Pickup', 'local_delivery' => 'Local delivery', _ => 'Courier' };
  bool get isCourier => type == 'ship';

  /// The stage in the words of this order's own flow (a courier order says Packing / Ready to ship / Shipped).
  String stageLabel([OnlineStage? s]) {
    final x = s ?? queuedStage ?? stage;
    if (!isCourier) return x.label;
    return switch (x) { OnlineStage.preparing => 'Packing', OnlineStage.ready => 'Ready to ship', OnlineStage.outForDelivery => 'Shipped', _ => x.label };
  }

  /// The next steps a person may press, in the order's own flow (same words as the server's flow table).
  List<OnlineStage> get nextStages {
    final flow = switch (type) {
      'pickup' => [OnlineStage.newOrder, OnlineStage.preparing, OnlineStage.ready, OnlineStage.handedOver],
      'local_delivery' => [OnlineStage.newOrder, OnlineStage.preparing, OnlineStage.ready, OnlineStage.outForDelivery, OnlineStage.delivered],
      _ => [OnlineStage.newOrder, OnlineStage.preparing, OnlineStage.ready, OnlineStage.outForDelivery, OnlineStage.delivered],
    };
    final at = flow.indexOf(stage);
    if (stage.isFinished || at < 0) return const [];
    return flow.sublist(at + 1);
  }

  OnlineOrder withStage(OnlineStage s, {OnlineStage? queued, bool? paid}) => OnlineOrder(
    id: id, orderNumber: orderNumber, type: type, stage: s, items: items, total: total, isPaid: paid ?? isPaid, updatedAt: updatedAt,
    customerName: customerName, customerPhone: customerPhone, address: address, pickupLocationName: pickupLocationName, currency: currency, subtotal: subtotal,
    shippingFee: shippingFee, tax: tax, paymentType: paymentType, notes: notes, createdAt: createdAt, locationId: locationId, queuedStage: queued, shipping: shipping,
  );

  factory OnlineOrder.fromJson(Map<String, dynamic> j) => OnlineOrder(
    id: '${j['id']}',
    orderNumber: '${j['orderNumber']}',
    type: '${j['type'] ?? 'pickup'}',
    stage: OnlineStageX.parse(j['stage'] as String?),
    items: [for (final e in (j['items'] as List? ?? const [])) if (e is Map) OnlineOrderItem.fromJson(e.cast<String, dynamic>())],
    total: (j['total'] as num?)?.toDouble() ?? 0,
    subtotal: (j['subtotal'] as num?)?.toDouble() ?? 0,
    shippingFee: (j['shippingFee'] as num?)?.toDouble() ?? 0,
    tax: (j['tax'] as num?)?.toDouble() ?? 0,
    isPaid: j['isPaid'] == true,
    updatedAt: DateTime.tryParse('${j['updatedAt']}') ?? DateTime.fromMillisecondsSinceEpoch(0),
    createdAt: DateTime.tryParse('${j['createdAt']}'),
    customerName: j['customerName'] as String?,
    customerPhone: j['customerPhone'] as String?,
    address: j['address'] as String?,
    pickupLocationName: (j['pickupLocation'] is Map ? (j['pickupLocation'] as Map)['name'] : j['pickupLocationName']) as String?,
    currency: j['currency'] as String?,
    paymentType: j['paymentType'] as String?,
    notes: j['notes'] as String?,
    locationId: j['locationId'] as String?,
    queuedStage: j['queuedStage'] == null ? null : OnlineStageX.parse(j['queuedStage'] as String?),
    shipping: ShippingInfo.fromJson(j['shipping']),
  );

  Map<String, dynamic> toJson() => {
    'id': id, 'orderNumber': orderNumber, 'type': type, 'stage': stage.wire, 'items': [for (final i in items) i.toJson()], 'total': total, 'subtotal': subtotal,
    'shippingFee': shippingFee, 'tax': tax, 'isPaid': isPaid, 'updatedAt': updatedAt.toUtc().toIso8601String(), 'createdAt': createdAt?.toUtc().toIso8601String(),
    'customerName': customerName, 'customerPhone': customerPhone, 'address': address, 'pickupLocationName': pickupLocationName, 'currency': currency,
    'paymentType': paymentType, 'notes': notes, 'locationId': locationId, if (queuedStage != null) 'queuedStage': queuedStage!.wire, if (shipping != null) 'shipping': shipping!.toJson(),
  };
}
