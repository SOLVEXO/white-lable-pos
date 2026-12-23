# L3.4 — courier (ship) orders at the till

The Online orders tab shows every storefront order of the store (needs the server capability `courierOrders`; older servers keep the old list).
Filter: All / Pickup / Local delivery / Courier. The first pull after the server learns `courierOrders` starts over once so older courier orders arrive.

| Till stage (courier words) | POS stage | Backend order status |
|---|---|---|
| New | new | pending |
| Packing | preparing | processing |
| Ready to ship | ready | processing (stage kept in `posFulfillment.stage`) |
| Shipped (courier name + tracking number, both optional) | out_for_delivery | shipped + tracking {carrier, trackingNumber, trackingUrl}; stock leaves the order's fulfilment location here |
| Delivered | delivered | delivered |
| Returned | existing till return flow ("Return items") | existing return statuses — no new status |
| Cancelled | cancelled | cancelled (reservation released) |

Packing slip: all types. Push + badge: all types (backend sends for every storefront order).
Tests: `test/l3_online_orders_test.dart` (group "L3.4 courier orders"); backend `pos.l3-online-orders.integration.spec.ts`.
Known (not changed): cancelling a PAID courier order through the till cancel path can answer "modified by someone else" (existing claim logic).
