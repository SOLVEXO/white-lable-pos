// ignore_for_file: avoid_print
// The human-paced driver every demo-tour chapter uses. Everything goes THROUGH THE UI (taps on what a user sees); nothing calls Get.toNamed.
//
// Pacing for a screen recording: ~2.5 s on every screen, ~1 s between taps, slow scrolling. A caption ("Chapter 8 · Inventory → Stock count")
// is drawn over the top of the app from the test only (a Navigator overlay entry) — nothing here ships in the app.
//
// Credentials come ONLY from --dart-define (DEMO_EMAIL, DEMO_PASSWORD, DEMO_PIN, optional DEMO_EMPLOYEE_EMAIL, DEMO_STORE_ID); they are never
// printed or written anywhere.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:integration_test/integration_test.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/main.dart' as app;
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

const demoEmail = String.fromEnvironment('DEMO_EMAIL');
const demoPassword = String.fromEnvironment('DEMO_PASSWORD');
const demoPin = String.fromEnvironment('DEMO_PIN');
const demoEmployeeEmail = String.fromEnvironment('DEMO_EMPLOYEE_EMAIL');
const demoStoreId = String.fromEnvironment('DEMO_STORE_ID');

/// A screen that could not be reached / a label that was not on screen. Recorded, never fatal to the chapter.
class StepFailure implements Exception {
  StepFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

class Tour {
  Tour(this.t, {required this.chapter, required this.title});
  final WidgetTester t;
  final int chapter;
  final String title;

  static const dwellTime = Duration(milliseconds: 2500);
  static const tapGap = Duration(milliseconds: 1000);

  final List<String> failures = [];
  final List<String> skipped = [];
  final ValueNotifier<String> _caption = ValueNotifier('');
  OverlayEntry? _entry;
  int stepsOk = 0;

  static IntegrationTestWidgetsFlutterBinding bind() =>
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // ── time ───────────────────────────────────────────────────────────────────────────────────────────────────────────
  Future<void> pumpFor(Duration d) async {
    final end = DateTime.now().add(d);
    while (DateTime.now().isBefore(end)) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  /// Rest on the screen so the viewer can read it.
  Future<void> dwell([Duration d = dwellTime]) => pumpFor(d);
  Future<void> gap() => pumpFor(tapGap);

  Future<bool> pumpUntil(
    bool Function() ok, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final end = DateTime.now().add(timeout);
    while (!ok()) {
      if (DateTime.now().isAfter(end)) return false;
      await t.pump(const Duration(milliseconds: 100));
    }
    return true;
  }

  // ── caption overlay (tour build only) ────────────────────────────────────────────────────────────────────────────────
  void _ensureOverlay() {
    final overlay = Get.key.currentState?.overlay;
    if (overlay == null) return;
    if (_entry != null && _entry!.mounted) return;
    _entry = OverlayEntry(
      builder: (context) => Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: IgnorePointer(
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(top: 6, left: 12, right: 12),
              child: ValueListenableBuilder<String>(
                valueListenable: _caption,
                builder: (_, text, _) => text.isEmpty
                    ? const SizedBox.shrink()
                    : Material(
                        color: Colors.transparent,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xDD140E0D),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            text,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_entry!);
  }

  /// "Chapter 8 · Inventory → Stock count"
  Future<void> caption(String where) async {
    _caption.value = 'Chapter $chapter · $title → $where';
    _ensureOverlay();
    await t.pump(const Duration(milliseconds: 50));
    print('▶ ${_caption.value}');
  }

  // ── finding & tapping ───────────────────────────────────────────────────────────────────────────────────────────────
  Finder _label(String label) => find.text(label);

  bool shows(String label) =>
      _label(label).evaluate().isNotEmpty ||
      find.textContaining(label).evaluate().isNotEmpty;
  bool onRoute(String route) => Get.currentRoute == route;

  /// Scrolls the nearest scrollable slowly until [label] is on screen. Returns false if it never appears.
  Future<bool> scrollTo(String label, {int maxSteps = 14}) async {
    for (var i = 0; i < maxSteps; i++) {
      if (shows(label)) {
        final f = _label(label).evaluate().isNotEmpty
            ? _label(label).first
            : find.textContaining(label).first;
        try {
          await t.ensureVisible(f);
        } catch (_) {}
        await t.pump(const Duration(milliseconds: 300));
        return true;
      }
      final scrollables = find.byType(Scrollable);
      if (scrollables.evaluate().isEmpty) return false;
      await t.drag(
        scrollables.first,
        const Offset(0, -260),
        warnIfMissed: false,
      );
      await pumpFor(const Duration(milliseconds: 500));
    }
    return shows(label);
  }

  /// Slowly scrolls a long screen down and back up, so a recording shows it all.
  Future<void> browse({int pages = 2}) async {
    final s = find.byType(Scrollable);
    if (s.evaluate().isEmpty) return;
    for (var i = 0; i < pages; i++) {
      await t.drag(s.first, const Offset(0, -320), warnIfMissed: false);
      await pumpFor(const Duration(milliseconds: 900));
    }
    for (var i = 0; i < pages; i++) {
      await t.drag(s.first, const Offset(0, 320), warnIfMissed: false);
      await pumpFor(const Duration(milliseconds: 300));
    }
  }

  /// Taps the text [label] (scrolling to it first), then waits one tap-gap.
  Future<void> tapText(String label, {bool last = false, int? index}) async {
    if (!await scrollTo(label)) throw StepFailure('"$label" is not on screen');
    final exact = _label(label);
    final f = exact.evaluate().isNotEmpty ? exact : find.textContaining(label);
    final target = index != null ? f.at(index) : (last ? f.last : f.first);
    await t.tap(target, warnIfMissed: false);
    await t.pump(const Duration(milliseconds: 200));
    await gap();
  }

  Future<void> tapKey(String key) async {
    final f = find.byKey(Key(key));
    if (f.evaluate().isEmpty) throw StepFailure('key "$key" is not on screen');
    await t.tap(f.first, warnIfMissed: false);
    await t.pump(const Duration(milliseconds: 200));
    await gap();
  }

  Future<void> tapTooltip(String tooltip) async {
    final f = find.byTooltip(tooltip);
    if (f.evaluate().isEmpty)
      throw StepFailure('tooltip "$tooltip" is not on screen');
    await t.tap(f.first, warnIfMissed: false);
    await t.pump(const Duration(milliseconds: 200));
    await gap();
  }

  Future<void> typeInto(int fieldIndex, String text) async {
    final f = find.byType(TextField);
    if (f.evaluate().length <= fieldIndex)
      throw StepFailure('text field #$fieldIndex is not on screen');
    await t.enterText(f.at(fieldIndex), text);
    await t.pump(const Duration(milliseconds: 300));
  }

  /// A key of the on-screen PIN pad (digits are plain Text).
  Future<void> tapPin(String pin) async {
    for (final d in pin.split('')) {
      final f = find.text(d);
      if (f.evaluate().isEmpty)
        throw StepFailure('PIN pad key $d is not on screen');
      await t.tap(f.first, warnIfMissed: false);
      await pumpFor(const Duration(milliseconds: 350));
    }
  }

  /// Back one screen the way a user does (the app bar / system back).
  Future<void> back() async {
    final nav = Get.key.currentState;
    if (nav != null && await nav.maybePop()) {
      await pumpFor(const Duration(milliseconds: 700));
    }
  }

  /// Backs out until [route] is current (max [max] screens). Used after a step that opened something we do not want to keep.
  Future<void> backTo(String route, {int max = 8}) async {
    for (var i = 0; i < max && Get.currentRoute != route; i++) {
      await back();
    }
  }

  /// Closes any open sheet / dialog by tapping the barrier area, then pops it (cancel path for a form we only wanted to show).
  Future<void> dismissTop() async {
    await back();
    await pumpFor(const Duration(milliseconds: 500));
  }

  // ── steps ────────────────────────────────────────────────────────────────────────────────────────────────────────────
  /// One screen of the tour: caption, do it, dwell 2.5 s. A failure is recorded and the chapter carries on (after the optional [recover]).
  Future<void> step(
    String where,
    Future<void> Function() body, {
    Future<void> Function()? recover,
  }) async {
    try {
      await caption(where);
      await body();
      await dwell();
      stepsOk++;
    } catch (e) {
      failures.add('$where — $e');
      print('✗ $where — $e');
      try {
        await (recover ?? back)();
      } catch (_) {}
    }
  }

  /// A step that needs hardware or a permission we may not have (printer, camera): skipped quietly if unavailable.
  Future<void> optional(
    String where,
    Future<void> Function() body, {
    Future<void> Function()? recover,
  }) async {
    try {
      await caption(where);
      await body();
      await dwell();
      stepsOk++;
    } catch (e) {
      skipped.add('$where — $e');
      print('↷ skipped: $where — $e');
      try {
        await (recover ?? back)();
      } catch (_) {}
    }
  }

  /// One screen (or a short walk) of the tour reached the way a user does: back to the POS home, the [start] tab, then each label in
  /// [path] (an owner-only row asks for the owner password, which is typed). The screen is browsed slowly, [extra] may do more on it,
  /// and we back out to the POS home afterwards. Failure = recorded, then back to the POS home.
  Future<void> visit(
    String where,
    List<String> path, {
    String start = 'More',
    Future<void> Function()? extra,
    bool browseIt = true,
    bool optionalStep = false,
  }) async {
    Future<void> body() async {
      await backTo(Routes.posHome);
      await tab(start);
      for (final label in path) {
        await tapText(label);
        await unlockOwnerIfAsked();
        await pumpFor(const Duration(milliseconds: 600));
      }
      await dwell();
      if (browseIt) await browse();
      if (extra != null) await extra();
    }

    Future<void> out() => backTo(Routes.posHome);
    if (optionalStep) {
      await optional(where, body, recover: out);
    } else {
      await step(where, body, recover: out);
    }
    try {
      await out();
    } catch (_) {}
  }

  void report() {
    print(
      '════ Chapter $chapter · $title: $stepsOk steps ok, ${failures.length} failed, ${skipped.length} skipped ════',
    );
    for (final f in failures) {
      print('  ✗ $f');
    }
    for (final s in skipped) {
      print('  ↷ $s');
    }
  }

  // ── session: get to a known state through the real screens ─────────────────────────────────────────────────────────────
  static bool _launched = false;

  /// Starts the real app once per process. [fresh] = a clean install (no session, onboarding not seen).
  Future<void> launch({bool fresh = false}) async {
    if (_launched) return;
    _launched = true;
    if (fresh) {
      await AppPreferences.clearPreference();
      await AppPreferences.clearTokens();
    }
    await AppPreferences.setPosSoundEffects(false);
    app.main();
    await t.pump();
    await pumpUntil(
      () => Get.currentRoute != '/' && Get.currentRoute.isNotEmpty,
      timeout: const Duration(seconds: 30),
    );
  }

  bool get _haveOwnerCreds => demoEmail.isNotEmpty && demoPassword.isNotEmpty;

  /// Waits for the splash to hand over and returns the route the app settled on.
  Future<String> settle() async {
    await pumpFor(const Duration(milliseconds: 2200));
    await pumpUntil(
      () => Get.currentRoute != Routes.splashScreen,
      timeout: const Duration(seconds: 25),
    );
    await pumpFor(const Duration(milliseconds: 800));
    return Get.currentRoute;
  }

  /// Skips the onboarding carousel the way a user would (Skip / Get started) if it is showing.
  Future<void> passOnboarding() async {
    if (Get.currentRoute != Routes.onboarding) return;
    if (shows('Skip')) {
      await tapText('Skip');
    } else {
      for (var i = 0; i < 3 && shows('Next'); i++) {
        await tapText('Next');
      }
      if (shows('Get started')) await tapText('Get started');
    }
    await pumpUntil(() => Get.currentRoute == Routes.posLogin);
  }

  /// Owner e-mail + password on the sign-in screen.
  Future<void> signInOwner() async {
    if (!_haveOwnerCreds)
      throw StepFailure(
        'DEMO_EMAIL / DEMO_PASSWORD were not provided (--dart-define)',
      );
    await typeInto(0, demoEmail);
    await typeInto(1, demoPassword);
    await gap();
    await tapText('Sign in', last: true);
    final ok = await pumpUntil(
      () => Get.currentRoute != Routes.posLogin,
      timeout: const Duration(seconds: 30),
    );
    if (!ok)
      throw StepFailure(
        'sign-in did not leave the login screen (wrong credentials, or the API is not reachable)',
      );
    await pumpFor(const Duration(seconds: 2));
  }

  /// From the store list: open the demo store (DEMO_STORE_ID, else the first card) → owner area.
  Future<void> openStoreFromList() async {
    await pumpUntil(
      () =>
          Get.currentRoute == Routes.sellerStores ||
          Get.currentRoute == Routes.sellerHome,
      timeout: const Duration(seconds: 25),
    );
    if (Get.currentRoute != Routes.sellerStores) return;
    await pumpUntil(() => shows('Open'), timeout: const Duration(seconds: 25));
    await dwell();
    await tapText('Open', index: 0);
    await pumpUntil(
      () => Get.currentRoute == Routes.sellerHome,
      timeout: const Duration(seconds: 15),
    );
  }

  /// A frozen-frame pause for a screenshot: prints `SHOT <name>` (tool/demo_tour.sh then runs `adb exec-out screencap`) and stops
  /// pumping for two real seconds so the captured frame is stable.
  Future<void> shot(String name) async {
    await pumpFor(const Duration(milliseconds: 600));
    print('SHOT $name');
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2200)),
    );
    await t.pump();
  }

  /// First time on this phone: Owner area → Launch → "Which register is this device?" → Register this device (a device record on the test store).
  Future<void> registerDeviceIfAsked() async {
    if (Get.currentRoute != Routes.posDeviceSetup) return;
    await dwell();
    final name = find.byKey(const Key('setupName'));
    if (name.evaluate().isNotEmpty) await t.enterText(name, 'Demo phone');
    await gap();
    // the register: pick the first one
    final dd = find.byKey(const Key('setupRegister'));
    if (dd.evaluate().isNotEmpty) {
      await t.tap(dd, warnIfMissed: false);
      await pumpFor(const Duration(milliseconds: 800));
      final items = find.byType(DropdownMenuItem<String>);
      if (items.evaluate().isNotEmpty)
        await t.tap(items.last, warnIfMissed: false);
      await gap();
    }
    await tapKey('setupConfirm');
    await pumpUntil(
      () => Get.currentRoute != Routes.posDeviceSetup,
      timeout: const Duration(seconds: 30),
    );
    await pumpFor(const Duration(seconds: 1));
  }

  /// An owner-only row asked for the owner's password (Routes.posOwnerGate): type it, Continue.
  Future<void> unlockOwnerIfAsked() async {
    if (Get.currentRoute != Routes.posOwnerGate) return;
    await dwell();
    if (demoPassword.isEmpty)
      throw StepFailure(
        'the owner gate appeared but DEMO_PASSWORD was not provided',
      );
    final pw = find.byKey(const Key('ownerGatePassword'));
    if (pw.evaluate().isEmpty && shows('I also have a password'))
      await tapText('I also have a password');
    final field = find.byKey(const Key('ownerGatePassword'));
    if (field.evaluate().isEmpty)
      throw StepFailure('no owner-password field on the owner gate');
    await t.enterText(field, demoPassword);
    await gap();
    await tapKey('ownerGateContinue');
    await pumpUntil(
      () => Get.currentRoute != Routes.posOwnerGate,
      timeout: const Duration(seconds: 20),
    );
    await pumpFor(const Duration(milliseconds: 800));
  }

  /// Owner area → "Launch" → (device setup the first time) → employee PIN login → open register → POS shell.
  Future<void> signInPinAndOpenRegister({bool shots = false}) async {
    if (demoPin.isEmpty)
      throw StepFailure('DEMO_PIN was not provided (--dart-define)');
    if (Get.currentRoute == Routes.sellerHome) {
      await tapText('Launch');
      await pumpUntil(
        () => Get.currentRoute != Routes.sellerHome,
        timeout: const Duration(seconds: 20),
      );
    }
    await registerDeviceIfAsked();
    if (Get.currentRoute == Routes.posPinLogin) {
      await pumpFor(const Duration(seconds: 2));
      if (shots) await shot('pin_login');
      if (shows('Select register')) {
        await tapText('Select register');
        await pumpFor(const Duration(milliseconds: 800));
        final tiles = find.byType(ListTile);
        if (tiles.evaluate().isNotEmpty)
          await t.tap(tiles.first, warnIfMissed: false);
        await gap();
      }
      await typeInto(
        0,
        demoEmployeeEmail.isNotEmpty ? demoEmployeeEmail : demoEmail,
      );
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump(const Duration(milliseconds: 400));
      await tapPin(demoPin);
      await pumpUntil(
        () => Get.currentRoute != Routes.posPinLogin,
        timeout: const Duration(seconds: 25),
      );
      await pumpFor(const Duration(seconds: 1));
    }
    if (Get.currentRoute == Routes.posOpenRegister) {
      await dwell();
      final fields = find.byType(TextField);
      if (fields.evaluate().isNotEmpty)
        await t.enterText(
          fields.first,
          '0',
        ); // opening float 0: a test store, no real money
      await gap();
      await tapText('Open Register & Start Shift');
      await pumpUntil(
        () => Get.currentRoute == Routes.posHome,
        timeout: const Duration(seconds: 25),
      );
    }
  }

  /// Gets to the POS shell (Home tab) from whatever the app starts in — through the real screens.
  Future<void> reachPosHome() async {
    await launch();
    var route = await settle();
    if (route == Routes.onboarding) {
      await passOnboarding();
      route = Get.currentRoute;
    }
    if (route == Routes.posLogin) {
      await signInOwner();
      route = Get.currentRoute;
    }
    if (route == Routes.sellerStores) {
      await openStoreFromList();
      route = Get.currentRoute;
    }
    if (route == Routes.sellerHome ||
        route == Routes.posPinLogin ||
        route == Routes.posOpenRegister) {
      await signInPinAndOpenRegister();
    }
    if (Get.currentRoute != Routes.posHome)
      throw StepFailure(
        'could not reach the POS home (stopped on ${Get.currentRoute})',
      );
    await pumpFor(const Duration(seconds: 2));
  }

  /// Bottom bar / rail destination by its label: Home, Sell, Orders, Stock, More.
  Future<void> tab(String label) async {
    if (Get.currentRoute != Routes.posHome) await backTo(Routes.posHome);
    final f = find.text(label);
    if (f.evaluate().isEmpty)
      throw StepFailure('tab "$label" is not on screen');
    await t.tap(f.last, warnIfMissed: false);
    await pumpFor(const Duration(milliseconds: 800));
    await gap();
  }

  /// More → [row]; opens the hub row by its title.
  Future<void> moreRow(String row) async {
    await tab('More');
    await tapText(row);
  }
}

/// Wraps a chapter body: runs it, prints the report, fails the test only if the chapter could not do anything at all.
Future<void> runChapter(
  WidgetTester t, {
  required int chapter,
  required String title,
  required Future<void> Function(Tour tour) body,
  bool fresh = false,
}) async {
  final tour = Tour(t, chapter: chapter, title: title);
  try {
    await tour.launch(fresh: fresh);
    await body(tour);
  } finally {
    tour.report();
  }
  expect(
    tour.stepsOk,
    greaterThan(0),
    reason: 'the chapter did not get through a single screen',
  );
  expect(
    tour.failures,
    isEmpty,
    reason:
        'some screens of chapter $chapter could not be reached: ${tour.failures.join(' | ')}',
  );
}
