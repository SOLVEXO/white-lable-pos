# Demo tour — narration script, commands and checklist

Automated, human-paced tour of every module of Solvexo POS on a **real phone**, driven by `integration_test` (`integration_test/demo_tour/`). Every screen is reached through the UI the way a user would (taps on More → …, never `Get.toNamed`). Each screen rests ~2.5 s, taps are ~1 s apart, long screens scroll slowly, and a caption ("Chapter 8 · Inventory → Stock count") is drawn over the top of the app **by the test only** (a Navigator overlay entry — nothing ships in the app).

## Safe by design

- **Test store only.** The tour sells one cash sale of a small test product (exact cash, no change). Raast stays on the mock provider; card screens are only opened.
- **Destructive or irreversible actions are opened, then backed out, never confirmed:** returns/voids, delete product/account, backup restore, unregister/revoke device, plan purchase.
- **Real side effects, by design:** chapter 1/2 register this phone as a till (a device record on the test store), chapter 3 opens a shift (float 0), chapter 4 makes one test sale, chapter 15 closes the shift.
- **Printer and camera scanner steps are skipped** gracefully without hardware or permission (listed as `skipped`, never failures).
- **Credentials only via `--dart-define`** (`DEMO_EMAIL`, `DEMO_PASSWORD`, `DEMO_PIN`, optional `DEMO_EMPLOYEE_EMAIL`, `DEMO_STORE_ID`); never written to a file or log.
- The tour talks to **the demo API on your Mac** (feature/jamibranch, which has the branding endpoint), against a database whose name you pin with `DEMO_DB_NAME`. The test config refuses any non-private API address (never production).
- Runs in **debug mode**: `flutter test` has no `--profile` for device integration tests. The debug banner is off in the app already.

## Commands

**1. Settings for the demo API — `solvexo-api/.env.demo`** (you create it by hand; git-ignored; I never read it). Easiest: `cp solvexo-api/dev/.env.dev solvexo-api/.env.demo`, then set
`MONGO_URI` to the **Solvexo test database** (its database name — the last path segment — must equal `DEMO_DB_NAME`) and `REDIS_URL` if your Redis is not on `localhost:6379`.
The variables that file needs (all in `dev/.env.dev` already): `MONGO_URI`, `REDIS_URL`, `JWT_SECRET`, `CSRF_SECRET`, `APPLE_TOKEN_ENC_KEY`, `KYB_ENC_KEY_V1`, `KYB_ENC_KEY_CURRENT`,
`POS_ENTITLEMENT_ENFORCED`, `POS_LEGACY_AUTH_ALLOWED`, `STORE_CREDIT_LEDGER`, `APP_NAME` (the SMTP / Stripe / Google / Apple ones stay blank).

**2. Start the demo API** (loads `.env.demo` with `node --env-file`, from an empty working directory so no `.env` is ever read; refuses unless the database name equals `DEMO_DB_NAME`; `edudeen` is always refused):

```bash
cd solvexo-api && npm run build            # once, and after API changes
DEMO_DB_NAME='<your test database name>' dev/demo-api.sh start      # also: status | stop
```

Side effects switched off by the script (exported before node starts, so `.env.demo` cannot re-enable them): `PAYMENTS_POLLER_ENABLED=false`, `CATALOG_MIGRATION=off`, `MEMORY_MONITOR=off`,
`MESSAGING_CAMPAIGNS_ENABLED=false`, `KYB_RETENTION_JOB_ENABLED=false`, `PLATFORM_LEDGER_ENABLED=false`, `PAYMENT_PROVIDER=manual` + blank Stripe keys (no real Stripe),
`PAYMENTS_PROVIDER_POS=mock`, `DEV_OTP_LOG=true` (transactional mail goes to `dev/.logs/demo-mail.log`, no SMTP), blank Slack/alert-email settings, and the POS fiscal-sweep / audit-seal / KYB-retention crons set to a date that never occurs.
**No flag exists** for the other ~80 scheduler jobs, store-owner custom SMTP, marketing e-mail channels, Firebase push, WhatsApp/Brevo calls, merchant webhooks, the exchange-rate fetch, or the boot-time writes (index creation, platform-plan catalog sync, seed rows, small migrations) — on a clean test database they have nothing to act on, but they are not switched off.

**3. Run the tour** from `pos/` (phone on the same Wi-Fi as the Mac, USB debugging on; one chapter at a time, never in parallel). You run this in your own Terminal so the password and PIN never enter the chat; the script never prints them and masks them in flutter's output:

```bash
# one chapter — chapter 1 is the smoke run
DEMO_DB_NAME='<test db name>' DEMO_EMAIL='<owner e-mail>' DEMO_PASSWORD='<owner password>' DEMO_PIN='<employee PIN>' \
  [DEMO_EMPLOYEE_EMAIL='<PIN user e-mail>'] [DEMO_STORE_ID='<store id>'] [API_URL='http://<Mac LAN IP>:3002'] \
  tool/demo_tour.sh 1

# the whole tour, in one go (chapters run one after another)
DEMO_DB_NAME=… DEMO_EMAIL=… DEMO_PASSWORD=… DEMO_PIN=… tool/demo_tour.sh all
```

Before it starts, the script refuses unless the API is the registered demo API, its database name equals `DEMO_DB_NAME`, the registered process owns the port, the API answers on the LAN **and the phone can reach it**. Device screenshots (`SHOT` lines) are saved to `docs/branding_screens/`.
Without the script (by hand): `flutter test integration_test/demo_tour/ch08_inventory.dart -d <device id> --dart-define=API_BASE_URL=http://<Mac LAN IP>:3002 --dart-define=APP_ENV=dev --dart-define=DEMO_EMAIL=… …` (this bypasses the database guard — prefer the script).
Each chapter reaches the POS home itself through the real screens, so any chapter can be run alone.

## Before you record — checklist (test store)

The tour never creates data. Make sure the **test store** has (add anything missing from the web dashboard or the app, with test values only):

- [ ] **Branding:** a logo on its web storefront — a custom header logo (Theme → Header → logo) or the store logo (Store settings → Logo). Without one the tour shows initials and chapter 1 fails on purpose.
- [ ] **Products with stock:** 3+ products, at least one with a barcode and stock > 0, one with a modifier group, one low-stock item; one *small* product to sell (the tour taps the first tiles in the grid).
- [ ] **A supplier** (and ideally one purchase order, one payable) so Supply screens are not empty.
- [ ] **A customer** (directory + one profile).
- [ ] **A staff member with a PIN** (the `DEMO_PIN` user; their e-mail is `DEMO_EMPLOYEE_EMAIL`, or the owner e-mail if the owner has a PIN) and at least one register.
- [ ] **A few past sales** (and ideally one return and one expense) so Orders, Reports, Pulse and the Daybook are not empty — ring them up as test sales, not real money.
- [ ] **An active POS plan** on the test store (otherwise the app shows the plan-inactive screen).
- [ ] Phone: same Wi-Fi as the Mac, screen kept awake, notifications silenced, Bluetooth printer off (or paired — printer steps skip without one).
- [ ] Close any shift left open by an earlier run (chapter 15 does it).

## Chapters

### Chapter 1 — Launch & branding, login, store select

Tour file: `integration_test/demo_tour/ch01_launch_login_store.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Splash (store logo cross-fades over the Solvexo tile) | Opens on every launch (the tour replays it once) | The store's logo and name from its website, cached on the device | `ch01_launch_login_store.dart` |
| Sign in | Sign-in screen (pre-login: keeps the Solvexo logo) | Owner e-mail + password | `ch01_launch_login_store.dart` |
| Choose a store | Your Stores → Open | Picks the store this till belongs to | `ch01_launch_login_store.dart` |
| Owner area header | Seller home (top of the screen) | Store logo + name as its website shows them | `ch01_launch_login_store.dart` |
| PIN screen / POS header | Launch → PIN login; POS home header | Same logo + name on the till | `ch01_launch_login_store.dart` |

### Chapter 2 — Owner area

Tour file: `integration_test/demo_tour/ch02_owner_area.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Owner gate | More → Devices (first owner-only row) | Owner password unlocks owner-only screens for a few minutes | `ch02_owner_area.dart` |
| Team & registers (seller home) | More → Team & registers | Employees, PINs, registers, locations | `ch02_owner_area.dart` |
| Store settings hub | More → Store settings | Receipt, payments, devices, security, backup in one place | `ch02_owner_area.dart` |
| Device setup / registration | Owner area → Launch (first time on a phone) | Registers this phone as a till for a register | `ch02_owner_area.dart` |
| Devices | Store settings → Devices | Registered tills; revoking one is opened, never confirmed | `ch02_owner_area.dart` |
| Plan status | More → Plan status | Read-only POS plan state; the app never sells a plan | `ch02_owner_area.dart` |

### Chapter 3 — PIN login, register, POS home

Tour file: `integration_test/demo_tour/ch03_pin_register_home.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| PIN login | Owner area → Launch → PIN login | Employee e-mail + 4-digit PIN | `ch03_pin_register_home.dart` |
| Open register | After PIN → Open Register & Start Shift | Starts a shift with an opening float (0 in the tour) | `ch03_pin_register_home.dart` |
| POS home | Bottom bar → Home | Today's sales, the register card, quick actions | `ch03_pin_register_home.dart` |

### Chapter 4 — Selling

Tour file: `integration_test/demo_tour/ch04_selling.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Search / scan | Sell → search box / Scan | Find a product by name, SKU or barcode (camera step skipped without permission) | `ch04_selling.dart` |
| Cart & modifiers | Sell → product → Add to sale; Cart | Lines, options and quantities | `ch04_selling.dart` |
| Discount | Sell → Discount | Percent or amount off; opened then closed | `ch04_selling.dart` |
| Hold sale / held sales | Sell → Hold; More → Held sales | Park a sale and resume it | `ch04_selling.dart` |
| Cash checkout (split tender) | Sell → Charge → Cash / Split payment | Exact cash on a small test product | `ch04_selling.dart` |
| Sale detail, receipt, tax invoice | Orders → a sale | Receipt preview; tax invoice when the sale has one | `ch04_selling.dart` |
| Receipt designer | More → Store settings → Receipt designer | What the printed receipt shows (opened, not changed) | `ch04_selling.dart` |

### Chapter 5 — Returns

Tour file: `integration_test/demo_tour/ch05_returns.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Return (opened, backed out) | Orders → a sale → Return or void | A return/void needs a manager; the tour never confirms one | `ch05_returns.dart` |

### Chapter 6 — Orders & day orders

Tour file: `integration_test/demo_tour/ch06_orders.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Orders | Bottom bar → Orders | Every sale of the shift/day | `ch06_orders.dart` |
| Day orders | More → Reports → Sales → Day orders | Orders of one business day | `ch06_orders.dart` |

### Chapter 7 — Catalog

Tour file: `integration_test/demo_tour/ch07_catalog.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Catalog | More → Catalog | Price, barcode, category, stock per product | `ch07_catalog.dart` |
| Products & pricing | More → Products & pricing | Hub for the catalog admin screens | `ch07_catalog.dart` |
| New product (cancelled) | Products & pricing → New product | The form is opened and left | `ch07_catalog.dart` |
| Categories | Products & pricing → Categories | Add, rename, delete categories | `ch07_catalog.dart` |
| Modifier groups | Products & pricing → Modifier groups | Options sold with a product | `ch07_catalog.dart` |
| Price books | Products & pricing → Price books | Alternative prices for a time or customer | `ch07_catalog.dart` |
| Import | Products & pricing → Import from CSV | Opened only | `ch07_catalog.dart` |

### Chapter 8 — Inventory

Tour file: `integration_test/demo_tour/ch08_inventory.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Overview | More → Inventory | Stock levels at a glance | `ch08_inventory.dart` |
| Stock list / detail | Inventory → Stock list → an item | Search items, see an item's stock | `ch08_inventory.dart` |
| Movements | Inventory → Movement history | Sales, returns, adjustments, counts | `ch08_inventory.dart` |
| Stock count | Inventory → Stock count | Count by scan (opened only) | `ch08_inventory.dart` |
| Limits | Inventory → Approval limits | What a cashier may change alone | `ch08_inventory.dart` |
| Needs attention | More → Sync & needs attention | Offline sales the server has not accepted | `ch08_inventory.dart` |
| Transfers / expiry | Inventory → Transfers / Expiring lots | Move stock between locations; lots near expiry | `ch08_inventory.dart` |
| Stock activity | Stock tab → Stock activity | Every change to stock | `ch08_inventory.dart` |

### Chapter 9 — Customers

Tour file: `integration_test/demo_tour/ch09_customers.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Directory | More → Customers | Search, add, store credit, points | `ch09_customers.dart` |
| Profile | Customers → a customer | History, balance, contact | `ch09_customers.dart` |

### Chapter 10 — Supply

Tour file: `integration_test/demo_tour/ch10_supply.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Suppliers / a supplier | More → Suppliers & purchase orders → Suppliers | Contacts, tax details, balances | `ch10_supply.dart` |
| Purchase orders / order form | … → Purchase orders → New order | Create/approve/send/receive; the form is cancelled | `ch10_supply.dart` |
| Receive stock | … → Receive stock | Receive goods without an order (opened only) | `ch10_supply.dart` |
| Payables / ledger | … → Payables → a supplier | What you owe, by age | `ch10_supply.dart` |

### Chapter 11 — Cash

Tour file: `integration_test/demo_tour/ch11_cash.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Cash & expenses | More → Cash & expenses | Cash in/out and expenses | `ch11_cash.dart` |
| Expenses / one expense | Cash → Expenses | Recorded expenses with receipts | `ch11_cash.dart` |
| Daybook | Cash → Daybook | Every cash movement of a day | `ch11_cash.dart` |

### Chapter 12 — Team

Tour file: `integration_test/demo_tour/ch12_team.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Clock | More → Clock in | Clock in/out, breaks | `ch12_team.dart` |
| Attendance / record | More → Attendance | Hours and corrections | `ch12_team.dart` |
| Roster | More → Roster | Who works when | `ch12_team.dart` |
| Report | More → Attendance report | Hours, late arrivals | `ch12_team.dart` |
| Roles & permissions | More → Roles & permissions | Who may do what | `ch12_team.dart` |
| Permissions | More → Permissions | Camera, Bluetooth, local network | `ch12_team.dart` |

### Chapter 13 — Reports

Tour file: `integration_test/demo_tour/ch13_reports.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Pulse | More → Business pulse | Today vs the same weekday last week | `ch13_reports.dart` |
| Reports | More → Reports → Sales / Profit / Payment mix | The eight reports | `ch13_reports.dart` |
| Range / daily | More → Date-range report / Daily report | Any period / one day | `ch13_reports.dart` |
| Session report / history | More → Shift summary / Shift history | This shift / past shifts | `ch13_reports.dart` |
| Audit log | More → Audit log | Who did what | `ch13_reports.dart` |

### Chapter 14 — Settings

Tour file: `integration_test/demo_tour/ch14_settings.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Payments setup | More → Store settings → Payments setup | Raast QR (mock provider); cards open only | `ch14_settings.dart` |
| Integrations | Store settings → Integrations | E-mail / SMS receipts | `ch14_settings.dart` |
| KYB | Store settings → Business verification | Needed for Raast QR | `ch14_settings.dart` |
| Tax profile | More → Store tax profile | NTN, STRN, returns policy | `ch14_settings.dart` |
| Time zone | Store settings → Store time zone | Where the business day starts | `ch14_settings.dart` |
| Alerts | Store settings → Notifications | Which alerts managers see | `ch14_settings.dart` |
| Security | Store settings → Security | Auto-lock, reprint PIN, hide costs | `ch14_settings.dart` |
| Backup & sync | Store settings → Backup & sync | What is waiting on this device | `ch14_settings.dart` |
| Offline mode | More → Offline mode | What works without internet | `ch14_settings.dart` |
| Plan status | More → Plan status | Read-only | `ch14_settings.dart` |

### Chapter 15 — Close register, end shift, lock

Tour file: `integration_test/demo_tour/ch15_close_lock.dart`

| Feature | Where in the app | How it is used | Tour file |
|---|---|---|---|
| Shift summary | Home → Shift summary | Cash, card, expected cash | `ch15_close_lock.dart` |
| Close shift | Home → Close shift | Counts the drawer and ends the test shift | `ch15_close_lock.dart` |
| Lock | Idle lock / Locked screen | PIN to unlock, or Switch user | `ch15_close_lock.dart` |

## Known limits

- The tour is written from the app's screens; chapters 2–15 have not all been run on a device yet. A step that cannot find its label is recorded as a failure in that chapter's report (the chapter carries on); fix the tour, not the app, unless it is a real app bug.
- The splash is replayed once in chapter 1 (the tour navigates to it) so the cross-fade can be shown; a user sees it at every launch. The native splash and app icon stay Solvexo by design.
- Google sign-in and push notifications are not used in the tour (e-mail/password only).
