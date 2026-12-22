# L3 — Online + store as one (summary)

## Done
- **Backend** (`solvexo-api`, branch `feature/jamibranch`, NOT on main): `PosOnlineOrdersService/Controller` (`api/pos/online-orders`), capability `onlineOrders`, route tiers (list/lookup/create/status = cashier; return = manager-with-limit; cancel needs a manager or approver token), additive `Order.channel`, `Order.posFulfillment`, `OrderItem.posReturnedQty`.
- Statuses new → preparing → ready → handed over / out for delivery → delivered, cancel; idempotent by `requestId`; staff attribution and audit (`online_order_status`, `online_order_created`, `online_order_return`).
- Till-created pickup / local-delivery / ship orders: server-priced, stock reserved all-or-nothing, paid now (cash goes into the open shift) or pay on delivery.
- One inventory: reservation via `committedStock`, released on cancel; availability shared with POS.
- Cross-channel return at the till: quantities claimed atomically, stock back to the till's location, refund by tender chain (gateway orders cannot be refunded in cash → clear message; cash/manual → `cash_out` on the open shift; store credit allowed).
- **App**: Orders tab → "Sales | Online orders (n)" switch (only when the server lists `onlineOrders`), badge on the Orders destination, new-order snackbar, search + scan (`SVXO:`), filters, detail with stage buttons, collect-payment, cancel / return with manager approval, packing slip via the printer framework, cart "Deliver to customer" sheet.
- **Local-first**: sealed SQLite cache (viewable offline, "as of …"), stage changes queued FIFO with idempotency keys, refused ones reported once and reverted by the next pull; cancel, return, till-created orders are online-only and fail fast with a message.
- Web hand-off: `WEB_HANDOFF_L3.md`.

## Deviations / not done
- **Exchange of an online order at the till is not atomic**: it is a return plus a separate new sale (TO ADD LATER: one-step exchange).
- Tax on till-created orders is rounded per line.
- Till customers have no real user account (customer push/e-mail no-op; WhatsApp by phone works).
- Fulfil-time stock drain does not prefer the order's location (existing `drainLocationStock` behaviour).
- No OS push for new orders: in-app badge + snackbar only (needs a push provider decision).
- No widget test of the host switch (capability logic is unit-tested; the host is a thin wrapper).

## Tests
Backend `pos.l3-online-orders.integration.spec.ts` (8). App `test/l3_online_orders_test.dart` (10).
