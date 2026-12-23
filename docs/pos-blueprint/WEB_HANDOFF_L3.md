# L3 — Web hand-off: online + store as one

For the web team (storefront checkout, order pages, seller dashboard). Backend only; no storefront UI was touched. All changes to `Order` / `OrderItem` are **additive**: old clients keep working.

## What the POS needs the storefront to set

| Field (on `Order`) | Values | Notes |
|---|---|---|
| `fulfillmentMethod` | `'ship'` (default) \| `'pickup'` | Already existed. `pickup` orders show up in the till's Online orders tab. |
| `localDelivery` | `true/false` | Already existed. `true` = store's own rider; shows as "Local delivery". |
| `pickupLocation` | `{ name, address, instructions }` | Already existed. Shown on the till and on the packing slip. |
| `fulfilmentLocationId` | StoreLocation id or `null` | NEW (L3.1). The store location the order is fulfilled from / picked up at. **When the order is fulfilled, stock leaves THAT location only**, never another. Set it at pickup checkout if the customer chooses a location. If absent, the `pickupLocation.name` is matched to a store location with that name; if that fails the old behaviour applies (the location holding the most stock). Till-created orders set `posFulfillment.locationId` themselves. |
| `channel` | `null` (storefront) \| `'pos'` | NEW. `'pos'` = created at a till ("buy in store, ship to customer"). |
| `posFulfillment` | object or `null` | NEW, set/owned by the POS. Storefront must treat it as read-only. Holds `stage`, `locationId`, `log[]`, `returns[]`. |
| `OrderItem.posReturnedQty` | number | NEW. Units already returned at a till. |

Storefront checkout: nothing new is *required*. To make an order appear in the till, send `fulfillmentMethod: 'pickup'` (with `pickupLocation`) or `localDelivery: true`. "Ship" orders appear only when the till filter "Ship" is chosen.

## Stages the till shows (stored in `posFulfillment.stage`, mapped onto the existing `SellerOrder.status`)

`new` → `preparing` → `ready` → `handed_over` (pickup) · `out_for_delivery` → `delivered` (delivery / ship) · `cancelled`.

| POS stage | `SellerOrder.status` |
|---|---|
| new | pending |
| preparing | processing |
| ready (pickup) | shipped (= "ready for pickup", fires the existing ready-for-pickup email/push/WhatsApp) |
| out_for_delivery | shipped (tracking "Local delivery" or the order number) |
| handed_over / delivered | delivered |
| cancelled | cancelled (releases reserved stock) |

Order pages can show `posFulfillment.stage` for finer wording ("Preparing", "Ready for pickup", "Out for delivery"); fall back to `status` when it is null.

## QR for pickup

Payload: `SVXO:<orderNumber>` (e.g. `SVXO:ORD-1766400000000-4821`). Show it as a QR code on the order confirmation / "my order" page and in the confirmation e-mail. The till scans it, or the cashier types the number.

## Notifications

Status changes go through `OrdersService.updateSellerOrderStatus`, so the customer gets the existing per-store channels (e-mail, push, WhatsApp, SMS where the store switched them on). Till-created orders have no storefront user (`userId = pos:<customer|walk-in>`): push/e-mail no-op, WhatsApp by phone number works.

## Stock

One inventory. A new order reserves `committedStock`; availability everywhere = `stock − committedStock − damaged − inTransit − expired`. POS sales reduce the same stock, so the storefront availability is correct right after POS sync. Cancelling releases the reservation.

## Endpoints (seller + POS device token; see ROUTE_TIERS.md for tiers)

`GET api/pos/online-orders/:storeId` (delta: `since` / `cursor`, `stage`, `type`, `q`) · `GET …/lookup?ref=` · `GET …/:orderId` · `POST …/:storeId` (create at till) · `POST …/:orderId/status` · `POST …/:orderId/return`.

Errors worth surfacing: `INSUFFICIENT_STOCK`, `PAYMENT_NOT_COLLECTED` (unpaid handover without a collected method), `STAGE_BACKWARDS`, `STAGE_NOT_FOR_TYPE`, `ORDER_CANCELLED`, `RETURN_EXCEEDS`, `GATEWAY_REFUND_ONLINE_ONLY` (gateway-paid order refunded in cash is refused: refund online), `GATEWAY_REFUND_FAILED`, `NO_OPEN_SHIFT`.

## Not built (web side or later)
- Storefront order page wording for `posFulfillment.stage`; QR rendering.
- Seller dashboard fulfilment view for `channel: 'pos'` orders.
