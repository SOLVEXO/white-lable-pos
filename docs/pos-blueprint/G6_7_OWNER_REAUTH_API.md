# G6.7 API change — owner unlock with Google / Apple (for the admin panel and web teams)

**Additive and backward compatible.** The password path is unchanged. Needs backend release #2 on production (capabilities feature `owner-reauth-google`).

## Findings (before the change)
- There is no separate "elevation" endpoint. A registered till holds only a device token; the owner's elevated session is the ordinary seller session from `POST /api/auth/login` (`role: seller`, email + password; 2FA challenge → `POST /api/auth/seller/two-factor/verify`). The app keeps that JWT in memory only (`OwnerSession`, 10 min sliding).
- Every owner-only screen/action goes through ONE prompt, `OwnerGateView` (route middleware, `OwnerGate.ensure`, the "I am the owner" button, plan screen, settings, inventory). Account deletion has its own re-auth (password or fresh Google/Apple) and is unchanged.
- Sign-in methods live on the seller row: `password` (hash, absent for Google-only), `authProvider` + `providerId` (one provider). The app could not read them before.

## What changed
1. `reauthMethods: ["password" | "google" | "apple"]` added to `data.user` of seller login / social-login responses, to `GET /api/auth/getprofile` (seller) and `ownerReauthMethods` to `GET /api/pos/devices/me` (so a till signed in earlier can learn it with only its device token).
2. `POST /api/auth/login` also accepts (no password/email then): `{ role:"seller", authProvider:"google"|"apple", token:<fresh ID token>, ownerStoreId:<till's store>, deviceId? }`. Checks: signature/issuer/expiry/audience (`GOOGLE_CLIENT_ID` / `APPLE_CLIENT_ID` lists, as at sign-in); `iat` within 5 min (and not in the future); the owner is found by the token's `sub` == stored `providerId` (never by e-mail) and must own `ownerStoreId`; the token's SHA-256 is stored once (unique index, TTL 2 h) so it works once. Result = exactly the password path's result (same JWT, or the same 2FA challenge).
3. Errors (HTTP / `code`): 401 `OWNER_REAUTH_INVALID_TOKEN`, 401 `OWNER_REAUTH_STALE`, 401 `OWNER_REAUTH_REUSED`, 403 `OWNER_REAUTH_WRONG_ACCOUNT`, 403 `OWNER_REAUTH_NOT_ENABLED`, 429 `OWNER_REAUTH_RATE_LIMITED`, 400 `OWNER_REAUTH_INVALID_REQUEST`.
4. Rate limit: route throttle 10/min/IP (unchanged) + 10 failed attempts per store per 10 min → 429. Every attempt on the new path writes a `pos_audit_logs` row (`owner_unlock_success | _failed | _challenge | _blocked`; `targetType: owner`, `targetId` = owner id, `deviceId` = device hint, `metadata`: method, outcome, reason, actorId, ip), in the same transaction as the used-token row on success. The token is never stored or logged. (The password path is not audited here: unchanged.)
5. `GET /api/pos/capabilities` lists `owner-reauth-google`.
6. New collection `used_reauth_tokens` (`tokenHash` unique, `expiresAt` TTL). Needs indexes built (autoIndex or `syncIndexes`) before the feature is relied on.

Route tier: stays on the public auth route (`POST /api/auth/login`, not an `/api/pos` route, so not in `POST_ROUTE_TIERS`); throttled; tested in `owner-reauth-google.integration.spec.ts`.

Tests: `solvexo-api/src/auth/owner-reauth-google.integration.spec.ts` (real Mongo, 23 tests).
