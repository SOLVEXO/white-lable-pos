
## Store branding from the store's website (Phase A)
- Web source: Store.name + (live theme header `logoSource==='custom' ? customLogoUrl : Store.logo`) — what the storefront header renders.
- API (solvexo-api, feature/jamibranch): new read-only `GET /api/pos/store/branding/:storeId` (PosAuthGuard, tenant-checked, tier `cashier`) → {storeId, displayName, logoUrl, updatedAt}. Reason: the public store-theme route has no store name/logo, and the seller routes need owner rights.
- App: `StoreBrandingService` (cache + stale-while-revalidate, cleared by `AppPreferences.onClearAll`), `StoreBrandLogo`, surfaces switched (splash cross-fade, PIN login, owner gate, POS rail/app bar, seller home), receipt falls back to the web logo only when no receipt logo is set.
- Tests: test/store_branding_test.dart (15). API: src/pos/pos-store-branding.spec.ts (4), route-tier + route-gating specs pass.
- Phase A fixes: branding route moved to `pos-store-settings.controller.ts`; updatedAt = max(Store.updatedAt, live theme lastPublishedAt) (published theme only); changed name/url counts as a change; logo download validated (image/* only, <= 2 MB, decodes at a capped size, previous cache kept on failure); 404/501 = silent, asked once per launch.

### Known pre-existing failures (not caused by this work, left alone)
- pos: test/seller_pos_management_test.dart "addRegister reloads all data on success" (fails with the branding changes stashed too).
- solvexo-api: `tsc --noEmit -p tsconfig.json` reports 5 errors in two old specs with broken imports (src/auth/apple-signin-5g1.integration.spec.ts, src/merchant-api/merchant-api.v1.spec.ts); `tsconfig.build.json` is clean. Out of scope by the owner's decision: do not touch.

## Phase B — demo tour (status)
- Written: integration_test/demo_tour/ (tour.dart driver + ch01…ch15, own flutter_test_config allowing LAN API hosts only), tool/demo_tour.sh, docs/DEMO_TOUR.md; Android cleartext http only in the debug + profile manifests (release manifest unchanged).
- INCIDENT (stopped): the local API was first started with `node dist/main` from solvexo-api/, which loaded `.env` -> the remote Mongo database `edudeen` (another product's). ~11:45-11:57 PKT on 2026-12-11; stopped by PID. Report given to the owner; nothing was undone on that database.
- API for the demo now: `solvexo-api/dev/demo-api.sh` (env file `.env.demo` created by the owner, empty cwd, DB-name guard against DEMO_DB_NAME, side-effect flags). `tool/demo_tour.sh` re-checks the database name and masks the password / PIN.
- NOT yet run on the phone: no chapter has been executed on a device; the owner runs `tool/demo_tour.sh 1` and pastes the output.

## Printing programme — P1 printer framework (status: built, awaiting owner approval)
- Audit: docs/printing_p1_audit.md. New code: lib/app/printing/ (models, drivers, raster, transport, ui). `ThermalPrinterService` is now a facade over per-device profiles; the receipt/tax-doc/daybook byte builders are untouched (golden thermal tests unchanged and green).
- Layers: transport (Network, Bluetooth Classic, BLE [iOS via print_bluetooth_thermal; Android = needs approval], USB stub, SystemPrint PDF fallback, VendorSdk interface) · language (EscPos/Tspl/Zpl/Cpcl drivers, each with a raster path) · role (receipt/label/kitchen).
- Profiles stored in pref `pos_printer_profiles_v1`; the old single printer migrates once to profile `receipt-main`; legacy keys keep being mirrored (safe downgrade).
- Bug caught by the golden snapshots: command text lost CR/LF (control chars → '?'); fixed in PrintDriver.ascii / LabelJob.latin1Safe.
- Design guard: label_rasterizer.dart allow-listed (printer bitmap, not UI); baseline stays empty.
- No new package. No API / database touched. Tests: test/printing/* (68) + golden_printing/*.
