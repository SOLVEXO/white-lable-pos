# L2.2 — On-device sale ledger, offline returns and exchanges

Backend (`solvexo-api`, `feature/jamibranch`, **NOT merged to main, NOT deployed**): `RefundSaleDto` gains `expectedCreditMinor`, `offline`, `clientCreatedAt`, `storeId`; refund and exchange accept the original as `key:<idempotencyKey>` with returned lines by `lineIndex`. App (`pos`, `feature/jamibranch`).

## 1. The sale ledger (`lib/utils/sale_ledger.dart`, `PendingSaleLocalStore` v6 table `sale_ledger`)
- Written for every sale: local-first sales in the SAME transaction as the queue row (`enqueueLocalSale(ledger:)`); sales the server makes (online path, online exchange) from the server's own per-line breakdown (`discountShareMinor`, `taxMinor`, `lineTotalMinor`). Per line: index, variant, name, qty, unit price, gross / discount share / tax; tenders with approval code + last 4; customer; local number, and the server number / sale id once synced (`noteSynced`).
- The maths is the server's own, ported (`allocateLargestRemainder`, `lineBreakdown`, `cumulativeShare`, `returnLineAmounts`) and tested against numbers produced by `pos-documents.util.ts` (3 cases incl. a tax-exempt line, odd discounts, unit-by-unit returns).
- Field-level encryption with the queue's AES-GCM key (names, prices, tenders, customer are in the sealed `enc` column; only the receipt numbers + date are plain, as lookup keys — they are printed on the receipt). A test checks the file bytes.
- Kept for the return window (30 days) and a size cap (5000), pruned automatically at the start of every sync pass; a sale still waiting in the queue is never pruned.
- "Already returned" is tracked locally: each offline return/exchange is noted on its sale's entry in the same transaction; and whenever the till sees a sale from the server (sales lookup / sale detail) the server's returned quantities are merged in (larger wins), so a return made at another till shows here.

## 2. Offline return / exchange (`OfflineReturnController`, screen `/pos/offline-return`, buttons on Orders: "Return without internet" / "Exchange without internet")
- Find by receipt number (R… / OFF- / INV- / the server number / the sale key a receipt QR carries), pick lines and quantities; the credit is computed from the ledger; `expectedCreditMinor` is sent. A `CN-` number needs the internet (the message says so).
- Server: `CREDIT_MISMATCH` (409) is raised BEFORE anything is written (return and exchange both); the row is parked in Needs attention with a plain message. An over-return (two tills) is a final 400 → parked. `ORIGINAL_NOT_SYNCED` = wait.
- Cash refund and cash difference work fully offline. Fail fast with a plain message: card / bank / other originals for a return, store credit, QR, an exchange that pays a card/bank original BACK, card/bank as the way to pay the difference, a sale older than the ledger or not on this till.
- Rules offline (from the cached POS settings): cashier-returns setting, amount limit, days limit, receipt shown → a manager must approve. Approval offline = a manager is signed in on the till (their PIN-session token rides with the row and the server judges it as of the moment of the return — `offline` + `clientCreatedAt`). A manager PIN cannot be verified without the server, so a cashier is told to have a manager sign in first.
- Queue: a return is a row `return:{originalKey, body}`, an exchange a row `exchange:{…}` — replayed alone, in order after the original sale, idempotent on the row key.
- Receipts: a "RETURN" / "EXCHANGE" receipt with the pending-sync note (printable).

## 3. Home-cart exchange mode
In the cart: "These are for an exchange" turns the items already rung up into the NEW items of an offline-capable exchange (priced locally with `PosTotals`); saving the exchange clears the cart. Same ledger, same queue.

## Tests
`test/l22_offline_returns_test.dart` (21): maths parity, ledger store (find, sealed, prune, server-returned merge), rules and online-only legs, end-to-end offline cash return (sale → return → replay in order with `expectedCreditMinor`), exchange, over-return refused locally, CREDIT_MISMATCH parked, over-return across two tills parked, wait on ORIGINAL_NOT_SYNCED, home-cart mode, screen. Backend: `pos.l2-exchange.integration.spec.ts` (19) incl. return by key / mismatch / over-return / replay. Full Flutter suite 2409 passed; `src/pos` 990 passed.

## NOT done / limits (honest list)
1. A sale that went through the "online attempt failed → queued" path (only coupon-less, non-QR, non-credit sales that lost the connection mid-request) has no ledger entry — its return needs the internet.
2. Returned quantities of OTHER tills reach this till only when it looks the sale up online (no background refresh of the whole ledger). Until then the server's check is the safeguard (the second return is parked).
3. Stock of returned units is not put back on the local shelf count until the return syncs and the catalogue pass runs.
4. No offline verification of a manager's PIN exists in the app (the existing approval sheet needs the server), so "manager approval offline" = a manager must be signed in on the till.
5. Mixed-tender cash+card originals: returns need the internet (only all-cash originals can be returned offline). Exchanges where the customer pays the difference work for any non-QR/non-credit original.
6. Not run on a device: the phone never appeared in `adb devices`; nothing was run against the live API.
