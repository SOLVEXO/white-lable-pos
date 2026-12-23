# L3.2 — production deploy, receipt overflow fix, till push notifications

## Deploy (solvexo-api → main)
- Backup tag `backup/pre-deploy-main-2026-12-22` → `2760d69d` (old main). main now at merge `79f02ab1` (`--no-ff`, pushed, never forced).
- **Rollback**: `git revert -m 1 79f02ab1` on main, or reset main to the tag (`2760d69d`).
- Capabilities before: `apiKeys … salesBatch` (21). After: the same plus `customersSync, exchanges, offlineApproval, onlineOrders, returnedSync`. New routes answer 401 without auth; `GET /health/version` 200.
- No new env vars, indexes or boot writes. The 4 CI suites that fail on main's own storefront code (13 tests: 3 store-content validators, route-auth-scan for brands/popups/SEO) are NOT from this work.
- CI was not re-awaited for the last merge of main into the branch (`34909e28`; only main's bookings/theme/woo/SEO changes came in).

## 3b Receipt "BOTTOM OVERFLOWED BY 12 PIXELS"
`receipt_panel.dart` footer scrolls inside a 60 % cap; `sale_success_view.dart` scrolls the page on short screens with a fixed-height receipt slot. Widget tests at 360×802, 411×731 and 320×568 (with the QR card) in `test/g24_screens_test.dart`.

## 3c Push notifications ("New online order #1234")
Backend (`solvexo-api`, branch only):
- `PosDevice.pushToken` / `pushTokenAt` (`select:false`, never returned by list), cleared on owner revoke and on the till's sign-out; one token belongs to one till.
- `POST api/pos/devices/me/push-token {token|null}` (device token; tier `public` = any signed-in till; capability `tillPush`).
- `NotificationsService.notifyPosTillsNewOnlineOrder` queues a `send-notification-pos-till` job (inline fallback if Redis is down); `FirebaseAdminService.sendToPosTills` sends only to ACTIVE tills of that store that hold a token and prunes dead tokens. Payload = title `New online order #1234`, a fixed body, and ids only (`type, storeId, orderId, orderNumber`) — no customer data.
- Hook: next to the existing seller "New order received" notification in `payment.service.ts` (one push per store per checkout, fire-and-forget; storefront behaviour unchanged).
- "Tills with the permission": every online-orders read is cashier-tier, so every active till qualifies; a per-employee filter is not possible because the push goes to the device, not a person.
- Specs: `pos.l32-push.integration.spec.ts` (6 tests, real Mongo, fake FCM).

App (`firebase_messaging ^15.1.0`, approved):
- `PushService` (`lib/app/data/services/push_service.dart`) with a `PushGateway` seam; starts when the shell opens, only on a registered till and a server advertising `tillPush`. Asks permission, registers/refreshes the token, foreground push → existing `OnlineOrderSyncService.sync()` (same badge + snackbar), tap / cold start → Orders → Online orders → that order (`openOrderFromPush`). Removed from the server on full sign-out; local-only forget on revoke (a call would 401).
- Android: `POST_NOTIFICATIONS` added to the manifest (and to the permission guard test + store checklist).
- Tests: `test/l32_push_test.dart` (7).
- Android shows the system banner when the app is in the background/closed; in the foreground the in-app snackbar is used. No local-notifications package was added.

### iOS — what the owner must do (not done; needs your Apple/Firebase accounts)
1. Apple Developer → Keys → create an **APNs Auth Key** (.p8); note Key ID and Team ID.
2. Firebase console → Project settings → Cloud Messaging → Apple app → upload the .p8 with Key ID + Team ID.
3. Apple Developer → Identifiers → the app's bundle id → enable **Push Notifications**; regenerate the provisioning profiles.
4. Xcode → Runner target → Signing & Capabilities → add **Push Notifications** and **Background Modes → Remote notifications** (creates `Runner.entitlements` with `aps-environment`; adds `UIBackgroundModes: remote-notification`). Not edited here, because the entitlement breaks signing until step 3 is done.
5. Re-download `GoogleService-Info.plist` only if the Firebase app was recreated; test on a real iPhone (simulators get no APNs token).
6. Backend env `FIREBASE_SERVICE_ACCOUNT` must be set on the server (otherwise sends are a silent no-op — also true for the existing seller push).

## Not done in this report
- Phone re-check (Step 2) and the profile-mode timing (Step 3a): the phone was unplugged. The temporary probe code was removed; nothing is committed for it.
