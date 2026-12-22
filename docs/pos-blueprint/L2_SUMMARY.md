# L2 — Exchanges: summary and what is NOT done

## Done (backend `solvexo-api` ac4d5bd0, app in this commit)

**Backend — `POST /api/pos/sales/:saleId/exchange`** (tier `cashier`, same rules as a return; POS plan required because it sells; capability `exchanges`)
- Body `{ return: <refund body>, sale: <sale body> }`, header `Idempotency-Key` (required). Response: `exchangeId`, `direction` (`customer_pays` / `store_refunds` / `even`), `returnedMinor`, `newMinor`, `netMinor`, the new sale and the return result with its credit note.
- Order: the return is CHECKED first without writing (status, quantities, return window, manager approval / limits, store-credit limit, open shift for a cash refund) → the new sale is made → the return is made. Derived keys `<key>:sale` / `<key>:return` make a retry finish a missing leg: never a second sale or refund. If the return leg fails after the sale exists: `409 EXCHANGE_INCOMPLETE`; repeat the same request.
- Links: `sale.exchange {…}`, `creditNote.exchangeId`, `refund.exchangeId`, audit `sale_exchanged`.
- Rules reused, not copied: it calls the same `createSale` / `refundSale` code, so return window, cashier-returns-off-by-default, manager approval, original-price protection (credit = what was paid, discounts pro-rated), stock in/out, audit entries, store-credit refund and cross-till refunds (the returning till's open shift) behave exactly as for returns and sales.
- Specs: `pos.l2-exchange.integration.spec.ts` (11): even, customer pays, store refunds, duplicate key, approval required (nothing written), outside the window (checked before the sale), quantity too high, bad shapes, resume after a failed return leg, offline-replay sale leg, shift counters / tax (invoice − credit note).

**App** — sale detail → **Exchange** (shown when the server advertises `exchanges`): pick the items back (qty, restock yes/no + reason, receipt presented), search and add new items (priced by the server quote), see "Customer pays / Store gives back / Even", choose the tender (cash / bank-other) and the refund method (original / store credit when the customer has credit), confirm once. Manager approval via the existing sheet; the done screen shows the credit note, the new sale and the net. Tests: `l2_exchange_test.dart` (9).

## Money design (deliberate)
Both documents keep their REAL tenders (the new sale in full, the return to the original method or store credit). No "exchange" tender was added to the money core, so later returns of either document, reports, tax (invoice − credit note), the daybook and accounting behave as for any other sale/return and nothing is counted twice. The drawer is right by construction (new total − returned value). What the customer hands over is only the difference: the till sends `amountTendered = handed + returned value`, so the server's change is correct.

## NOT done in this commit (honest list)
1. **Offline exchange.** The app flow is online-only (the original sale must be loaded, the new items priced by the server quote). A true offline cash exchange needs the home cart's local pricing and a queued `exchange` operation behind the original sale in the sync queue (with a server id for the original). The backend already accepts an offline-replayed sale leg inside an exchange (tested). Recommended next step: an "exchange mode" in the home cart (credit banner, Charge → exchange) + an `exchange` row kind in the queue; originals that are still only on the device must sync first.
2. **Card as the customer's tender** in an exchange (needs the external-terminal approval code field).
3. **Scan/lookup of the original by receipt number** inside the exchange screen (today it starts from the sale detail / transaction list; the Returns lookup by R…/OFF-/INV-/CN- is reachable via the sales search, which already resolves those numbers).
4. **Combined exchange receipt** (one printed receipt with both sides + net). The done screen shows both; the two documents print separately (invoice, credit note).
5. **Part C — offline customers** (customer cache with delta sync, offline attach, offline-created customers synced with phone dedupe, "last known" balances). Not started: it needs a customers delta endpoint on the backend first.
6. **Reports spot-check:** shift counters and tax are tested; payment-mix and daybook rely on the standard documents (no new tender), but were not given a dedicated exchange spec.
7. **Phone check:** the phone never appeared in `adb devices` during this session.
