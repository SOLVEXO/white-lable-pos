# L2 / L2.1 — Exchanges and offline customers: summary and what is NOT done

Backend `solvexo-api` (branch `feature/jamibranch`, **NOT merged to main, NOT deployed** — goes to production together with the rest of L2 after the phone check): `ac4d5bd0` (L2), `f3400e9f` (exchange credit), `92fbdcd0` (exchange by key), customers sync commit after it.

## Money design (L2.1 — replaces the first "gross legs" design)
- The value of the returned items is an internal tender **`exchange_credit`** on the NEW sale, linked to the original (exchange id + the original sale's tender breakdown, pro-rated). It is not cash, not store credit, never touches the drawer or the terminal, never appears in cash/card totals; reports show it as its own "Exchange credit" line (net 0).
- The credit note's refund leg = "applied to exchange" (no money out). **Only the difference moves real money:** the customer pays it (cash / card on the bank terminal with approval code + last 4 / bank / other / a split), or the store pays it back (original method / cash / store credit). Cash change is worked out on the difference only. The old `amountTendered` + returned-value trick is gone.
- A later return of the new sale refunds the exchange-credit part through the ORIGINAL sale's tenders (card stays card with the original approval code, bank stays bank, cash stays cash); only the real-money part follows the new sale's own tenders.
- Specs (`pos.l2-exchange.integration.spec.ts`, 17 tests; `pos.l2-exchange-reports.integration.spec.ts`): customer pays / store refunds / even, card-paid original → return of the new item refunds to CARD, payment mix and daybook show no fake cash and no double counting, duplicate key, offline replay, idempotency, forgery of `exchange_credit` refused, void of an exchange sale refused (use a return), Raast-paid original refused.

## App
- Exchange screen with a **Find sale** field (R… / OFF- / INV- / CN-), return items (qty, restock, receipt presented), new items (search, server quote), net headline, pay-the-difference (cash with change, card, split) or refund choice, manager approval, **one combined printed exchange receipt** (returned items, new items, exchange credit, difference paid/refunded, net). Invoice and credit note stay reprintable separately.
- Entry points: sale detail → Exchange (when the server advertises `exchanges`), Orders → Start an exchange.

## Offline (item 6) — what is done and what is NOT
**Done (tested):**
- Backend: `POST sales/key:<idempotencyKey>/exchange` names the original by the key it was queued under; returned lines go by `lineIndex` (no server item ids are needed). Original not on the server yet → `409 ORIGINAL_NOT_SYNCED` (a wait, not a refusal). Idempotent, spec in `pos.l2-exchange.integration.spec.ts`.
- App: an exchange is a queue row (`PendingSaleSyncService.enqueueExchange`: the new sale's offline body + `exchange:{originalKey, return}`), stored/encrypted/receipted/stock-accounted like any queued sale; replayed ALONE and IN ORDER after the original sale, idempotent (the row key is the exchange's Idempotency-Key); waits with a backoff while the original is not on the server; a definite "no" parks it for a manager. `test/l2_offline_exchange_queue_test.dart` (5 tests).

**NOT done — the offline exchange SCREEN.** Nothing in the UI creates such a queue row yet. Reason: it needs, on the device, (a) the original sale with per-line net/tax/discount amounts (today only the printed receipt text and the sale body are kept, no returnable-amount ledger) and (b) local search/pricing for the new items inside the exchange screen. Doing this by estimating the credit would risk a different amount than the server computes. The safe design is a small on-device "return ledger" written at sale time (per line gross/discount/net/tax, from the same `lineBreakdown` rules) plus an `expectedCreditMinor` check on the server that parks the row on a mismatch. Estimated ~1 day; I did not start it without your OK on that design. Until then: exchanges need the internet and say so ("the server says yes or no right away"); a return/new sale can still be made separately offline.

## Part C — offline customers (item 7) — DONE
- Backend: `GET /api/pos/customers/sync/:storeId?since=&cursor=&limit=` (keyset on updatedAt+_id, tombstones for deleted customers, per row: name, phone, e-mail, `priceBookId`, `userId`, LAST-KNOWN `creditBalanceMinor` / `loyaltyPoints` / tier). Capability `customersSync`. Create-by-phone dedupe already existed (same phone → the existing customer, `existing:true`). Spec `pos.l21-customers-sync.integration.spec.ts`.
- App: `CustomerLocalStore` (sqflite, every row sealed with the queue's AES-GCM key; search in memory), `CustomerSyncService` (pull delta pages, push customers added offline, background upkeep: on start, when the server comes back, every 5 min). Picker offline lists the local copy ("as of <time>" banner) incl. customers waiting to be sent; **Add customer works offline** (kept on the till, same phone = same person, sent later); a sale that names a till-made customer waits until that customer is on the server, then goes with the server id; if the server refuses that customer for good the sale still goes, without the link. Balances are "last known"; spending store credit / points stays an online check (unchanged). Editing a customer stays online-only.
- Tests: `test/l2_offline_customers_test.dart` (9).

## Other
- Phone check: the phone never appeared in `adb devices` in this session; nothing was run against the live API.
- Not touched: `main` in either repo; no new package; no local API, no real database.
