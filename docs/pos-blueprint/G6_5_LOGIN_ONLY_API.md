# G6.5 API change — POS client is login-only (for the admin panel and web teams)

**Additive and backward compatible.** Every client that does not send the new header behaves exactly as before.

## What changed

`POST /api/auth/social-login` (Google / Apple / Facebook) now looks at one request header:

```
X-Solvexo-Client: pos
```

| Request | Identity already has an account | Identity has no account |
|---|---|---|
| **With** `X-Solvexo-Client: pos` | Signs in as before (same checks: deleted, suspended, two-factor) | **Refused. Nothing is written.** `401 { "statusCode": 401, "code": "ACCOUNT_NOT_FOUND", "message": "No Solvexo account found for this sign-in. Create your account and store on Solvexo first, then sign in here." }` |
| Without it (storefront, web, anything else) | Unchanged | Unchanged: the account is created on first sign-in (`data.isNewUser: true`) |

- The header value is compared case-insensitively. Any value other than `pos` is ignored.
- The error keeps its `code` end to end (previously every social-login error was flattened to a plain 401 message). Other error responses are unchanged.
- Code: `AuthController.socialLogin` (reads the header) → `AuthService.socialLogin(dto, { loginOnly })` → `finishSocialLogin`, which throws before it creates anything.
- `finishSocialLogin` is also used by the store-level social login (`customer-social-login`): it is called without the option, so that flow is unchanged.
- Email + password (`/api/auth/login`) never creates an account, so it needed no change. `/api/auth/register` is **not** blocked for the POS header (the app no longer calls it).

## For the admin panel

Nothing to build. Support note: a store owner who says "the POS app says there is no Solvexo account" signed in with a Google or Apple identity that has no seller account. They create the account and the store on the web first; the same Google identity then works in the app.

## Tests

`src/auth/pos-login-only.integration.spec.ts` (real Mongo): POS + unknown Google → `ACCOUNT_NOT_FOUND`, zero sellers and zero buyers written; POS + unknown Apple → same; POS + existing seller → signs in, no second account; POS + suspended seller → still refused with the suspension message; no header / `storefront` header / buyer role → unchanged sign-up; the controller reads the header.

## Production today (`c889af0`) behaves like "no header" for everyone

Production does not have this change until backend release #2. Until then a POS sign-in with an unknown Google identity **creates a seller account** (see `RELEASE_PLAN.md` §b.8 for what such an account looks like). The app protects itself: a response with `data.isNewUser: true` is refused and its session is never saved. The account already created on the server is not removed by the app.
