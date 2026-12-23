# L2.3 — offline manager approval, restock, ledger on every path, returned-quantity refresh

## 1. Offline manager-PIN approval
**Correction first:** before L2.3 there was NO offline PIN check anywhere (the approval sheet called the server). L1_SUMMARY, PARITY_PLAN and L2_2_SUMMARY said otherwise; they are corrected.

**On the till (`OfflineApprovalService`, no new package — `cryptography` + `flutter_secure_storage` were already in the app):**
- When a manager PIN-signs-in ONLINE (cashier sign-in, the approval sheet, idle-unlock), the till derives a verifier: PBKDF2-HMAC-SHA256, 150 000 rounds, 16-byte random salt per manager. The PIN and the server's bcrypt hash are never stored.
- Verifiers, the per-device key, attempt counters and the report outbox are ONE blob sealed with AES-256-GCM; the key lives in the Keychain / Keystore (`AesGcmQueueCipher`). Nothing readable in prefs/backup.
- Refreshed on every background pass (`OfflineUpkeepService`, on start / link up / every 10 min) and on each manager login from `GET pos/offline-approvers/:storeId` (active managers + `pinVersion` + this device's key). A verifier is **deleted** when the manager is deactivated, removed, no longer a manager, or their PIN changed (pinVersion differs). A revoked/reset device wipes everything.
- Attempt limits per manager, shared by every screen (one service, persisted sealed): 5 wrong → locked 5 min, then 15 / 60 / 240 (escalating, not reset by a restart; a right PIN is refused while locked).
- A correct PIN returns `offapp.<payload>.<mac>` (payload: approver id, store, time, nonce, pinVersion; HMAC-SHA256 with the device key). It travels exactly where a manager token goes (discount/custom item, return/exchange rows, expired-lot header, reprint), so every approval flow works offline through the one `ManagerApproval` sheet. The sheet only falls back to this when the server was unreachable.
- Reprint with no queue row: the approval waits in the sealed outbox and is reported (`POST pos/offline-approvals/:storeId/report`) when online.

**Server:** `verifyEmployeeToken` accepts `offapp.*`: MAC valid for THIS store and THIS device (key = HMAC(server secret, store+device)), approval not after the sale and not >36 h before it, employee exists, is a manager, active and has the same PIN version. Anything else → no approval → the row is parked. Every accepted offline approval: audit `offline_approval_used` (once per nonce), `approvedOffline:true` + approver on the sale and on the credit note; reprint reports: `offline_approval_reported` / `offline_approval_rejected`. Owner list: `GET pos/offline-approvals/:storeId` (manager PIN session / owner), app: Settings → Activity log → the shield-check icon (Offline approvals).

**Limits (honest):** only managers who signed in on THIS till while online can approve offline. The employee record has no deactivation timestamp, so "active at clientCreatedAt" is judged by the state at sync (stricter, never looser): a manager deactivated after approving also parks the row. The device key means a stolen, unlocked, un-revoked till could mint approvals — mitigated by audit + owner review + revoke. Cash in/out and expiry-sale flows stay online-only where the app already needed the server for them; the approval itself works anywhere the sheet is used.

## 2. Restock
Offline return/exchange screen: "Put the returned items back on the shelf" (default on; off sends `restock:false, restockReason:'damaged'`). On: a negative stock delta is written in the same transaction, so the grid count rises at once; it is settled by the same mechanism as sales (purged when a catalogue pass that started after the sync carries it).

## 3. Ledger on every sale path
A sale queued after a lost connection mid-request now writes its ledger entry (built from the local cart) in the same transaction as the queue row (`PosRepository.createSale(ledgerFor:)` → `enqueue(ledger:)`). Held-sale completion goes through the same `_sendSale`.

## 4. "Already returned" refresh
`GET pos/sales/returned/:storeId?since=` (≤ 30 days, keyed by the sale's idempotency key, per-line returned qty, paged by credit-note time) and the app's background refresher with a saved cursor; larger qty wins.

## Tests
Backend `pos.l23-offline-approval.integration.spec.ts` (7): signed approval accepted + recorded + audited once + listed; forged / other-till / tampered / wrong-store refused; deactivated, PIN-changed, demoted approver refused at sync (no sale written); too-late/too-early approvals refused; returned delta; reprint report. App `test/l23_offline_approval_test.dart` (11): correct PIN offline (MAC verified), sealed blob, wrong-PIN lockout + escalation + restart persistence, per-manager, verifier removal, wipe, outbox, restock delta + reconcile, queued-sale ledger, refresher.
