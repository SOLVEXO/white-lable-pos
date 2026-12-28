import 'package:solvexo_pos/app/modules/pos_reports/controllers/pulse_controller.dart';
import 'dart:async';
import 'package:solvexo_pos/app/data/customer_display/customer_display_service.dart';
import 'package:solvexo_pos/app/data/customer_display/second_display.dart' show secondDisplayMain;
import 'package:solvexo_pos/app/data/home_grid/home_grid_cache.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant_service.dart';
import 'package:solvexo_pos/app/data/scale/scale_rules_cache.dart';
import 'package:solvexo_pos/app/data/promotions/promotion_cache.dart';
import 'package:solvexo_pos/app/data/services/fleet_service.dart';
import 'package:solvexo_pos/config/app_version.dart';
import 'package:flutter/foundation.dart';
import 'package:solvexo_pos/app/components/network_status_banner.dart';
import 'package:solvexo_pos/app/data/repositories/auth_repository.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/network_status_service.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';
import 'package:solvexo_pos/app/data/services/catalog_sync_service.dart';
import 'package:solvexo_pos/app/data/services/customer_sync_service.dart';
import 'package:solvexo_pos/app/data/services/offline_upkeep_service.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/data/local/online_order_local_store.dart';
import 'package:solvexo_pos/app/modules/pos_online_orders/views/online_orders_view.dart' show listenForArrivals, openOrderFromPush;
import 'package:solvexo_pos/app/data/services/push_service.dart';
import 'package:solvexo_pos/app/data/services/theme_preference.dart';
import 'package:solvexo_pos/app/data/services/price_freshness.dart';
import 'package:solvexo_pos/app/data/services/idle_lock_service.dart';
import 'package:solvexo_pos/config/app_brand.dart';
import 'package:solvexo_pos/config/app_env.dart';
import 'package:solvexo_pos/config/debug_launch_params.dart';
import 'package:solvexo_pos/config/telemetry.dart';
import 'package:solvexo_pos/app/data/services/pending_cash_sync_service.dart';
import 'package:solvexo_pos/app/data/services/pending_team_sync_service.dart';
import 'package:solvexo_pos/app/modules/pos_team/controllers/clock_controller.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/pos_device_service.dart';
import 'package:solvexo_pos/app/modules/pos_device/views/pos_lock_overlay.dart';
import 'package:solvexo_pos/app/data/services/pos_entitlement_service.dart';
import 'package:solvexo_pos/app/data/services/thermal_printer_service.dart';
import 'package:solvexo_pos/app/network/dio_service.dart';
import 'package:solvexo_pos/utils/money.dart';
import 'package:solvexo_pos/firebase_options.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:solvexo_pos/app/data/terminal/built_in_terminal.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:solvexo_pos/app/l10n/app_locale.dart';
import 'package:solvexo_pos/app/l10n/app_translations.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/data/services/store_branding_service.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// The largest OS text scale the app honours (G6.3: 1.3; every screen is checked at it).
const double kMaxTextScale = 1.2;

void main() {
  // Release builds: no print()/debugPrint output (it can carry request data) and every uncaught error goes to Crashlytics, scrubbed.
  runZonedGuarded(
    () => _bootstrap(),
    (error, stack) => Telemetry.record(error, stack, fatal: true),
    zoneSpecification: kReleaseMode ? ZoneSpecification(print: (self, parent, zone, line) {}) : null,
  );
}

Future<void> _bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerDesignFontLicenses();
  if (kReleaseMode) debugPrint = (String? message, {int? wrapWidth}) {};

  // A release build never starts against a missing, non-https or local backend.
  final envProblem = AppEnv.validate(release: kReleaseMode);
  if (envProblem != null) {
    runApp(_ConfigErrorApp(message: envProblem));
    return;
  }

  DioService.onForceLogout = () {
    if (Get.currentRoute != Routes.posLogin) {
      Get.offAllNamed(Routes.posLogin);
    }
  };

  DioService.onDeviceRevoked = (code) async {
    if (Get.isRegistered<PosDeviceService>()) await Get.find<PosDeviceService>().handleRevoked(code);
    if (Get.currentRoute != Routes.posLogin) Get.offAllNamed(Routes.posLogin);
  };

  DioService.onLegacyAuthDisabled = () {
    if (Get.currentRoute != Routes.posDeviceSetup && !AppPreferences.cachedDeviceMode) Get.toNamed(Routes.posDeviceSetup);
  };

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await Telemetry.init();
  Telemetry.installHandlers();

  await SharedPreferences.getInstance();
  await DebugLaunchParams.seed(); // debug builds only; no-op unless a SEED= launch parameter is set
  // Warms AppPreferences' sync in-memory cache so PosAccessMiddleware can
  // guard routes without an async gap — see AppPreferences.warmCache().
  await AppPreferences.warmCache();
  // G6.4: the device's appearance choice, before the first frame (no light → dark flash)
  await Get.put(ThemePreference(), permanent: true).init();
  await Get.put(AppLocalePreference(), permanent: true).init();
  await AppVersion.load(); // L12: the installed app's real version + build
  await PriceFreshness.load(); // L1.1: how old prices may get before the sale screen turns amber
  // G6.2: what the backend supports — the cached answer first (offline starts), then one probe in the background on every start; a store switch
  // re-checks (the home screen also re-checks after each login)
  await ServerCapabilities.loadCached();
  unawaited(ServerCapabilities.refresh());
  // Store branding (name + logo from the store's website): the cache first, so every branded screen is right on a cold start,
  // offline; one background revalidation per launch; re-brand at once on a store switch; cache dropped on sign-out / device reset.
  final branding = Get.put(StoreBrandingService(), permanent: true);
  await branding.load();
  AppPreferences.onStoreChanged = () {
    unawaited(ServerCapabilities.refresh());
    unawaited(branding.onStoreChanged());
  };
  AppPreferences.onClearAll = branding.clear;
  if ((AppPreferences.cachedToken ?? '').isNotEmpty) unawaited(branding.refresh());
  // Last-known store currency, so amounts render in the right currency/decimals before settings load.
  final cachedCurrency = await AppPreferences.getStoreCurrency();
  Money.configure(currency: cachedCurrency.code, exponent: cachedCurrency.exponent);
  // Re-verifies the cached role against a fresh server call rather than
  // trusting it indefinitely (Phase 4) — fired in the background, same
  // non-blocking pattern as the other background refreshes,
  // rather than delaying boot on a network round-trip. Only worth calling
  // if a session already exists; a fresh install has no token to check.
  // (A registered device's token can't read the account profile — and its role was set locally at registration.)
  if ((AppPreferences.cachedToken ?? '').isNotEmpty && !AppPreferences.cachedDeviceMode) {
    unawaited(
      AuthRepository().getProfile().then((role) {
        if (role != null && role.isNotEmpty) AppPreferences.setUserRole(role);
      }),
    );
  }
  await Get.put(NetworkStatusService(), permanent: true).init();
  // Must come after NetworkStatusService — it looks that up in its own
  // init() to listen for reconnects and drain the offline sale queue.
  // L1: real reachability (health ping + circuit breaker) — the sync engine, the catalogue pass and the online-only tenders all read it.
  Get.put(ReachabilityService(), permanent: true).start();
  await Get.put(
    PendingSaleSyncService(
      hasCredentials: () => (AppPreferences.cachedToken ?? '').isNotEmpty,
      batchSize: 25, // POST sales/batch when the backend has it
      periodicEvery: const Duration(seconds: 60),
      onSalesSynced: () async => Get.isRegistered<CatalogSyncService>() ? Get.find<CatalogSyncService>().sync() : null,
      beforeReplay: CustomerSyncService.shared.pushForCurrentStore,
      customerIdMapper: CustomerSyncService.shared.serverId,
    ),
    permanent: true,
  ).init();
  // L1: the till's own copy of the catalogue, refreshed in the background by delta sync (selling never waits for it).
  unawaited(Get.put(CatalogSyncService.wired(), permanent: true).start());
  // L2.1: the till's own copy of the customers (offline attach / add), kept current in the background.
  CustomerSyncService.shared.start();
  // L2.3: manager-approval verifiers, offline-approval reports and "already returned" kept fresh while online.
  OfflineUpkeepService.shared.start();
  PromotionCache.shared.start();
  unawaited(ScaleRulesCache.shared.loadLocal().then((_) => ScaleRulesCache.shared.refresh()));
  unawaited(HomeGridCache.shared.loadLocal().then((_) => HomeGridCache.shared.refresh()));
  unawaited(RestaurantService.shared.resume()); // L8: tickets + kitchen pairing come back; the setup refreshes in the background
  unawaited(CustomerDisplayService.shared.load()); // L4: only starts anything when the owner switched the display on
  // L3: the till's copy of the store's online orders (offline list, queued stage changes, the new-order badge).
  final onlineOrders = Get.put(OnlineOrderSyncService(repository: PosRepository(), store: OnlineOrderLocalStore()), permanent: true);
  onlineOrders.start();
  listenForArrivals(onlineOrders);
  // L3.2: "New online order" pushes (a registered till on a server that advertises `tillPush`); started when the shell opens.
  Get.put(PushService(onOpenOrder: openOrderFromPush), permanent: true);
  // G3.5: the separate offline queue of cash in / out, drawer expenses and receipt photos (the sale queue above is untouched).
  await Get.put(PendingCashSyncService(hasCredentials: () => (AppPreferences.cachedToken ?? '').isNotEmpty), permanent: true).init();
  // G3.6: the offline queue of clock events and the clock controller shared by the clock screen, the Home card and the hub badge.
  await Get.put(PendingTeamSyncService(hasCredentials: () => (AppPreferences.cachedToken ?? '').isNotEmpty), permanent: true).init();
  Get.put(TeamClockController(), permanent: true);
  // G4.0: the business pulse shared by the pulse screen and the manager's Home card (it asks nothing until a manager opens Home).
  Get.put(BusinessPulseController(), permanent: true);
  Get.put(PosEntitlementService(), permanent: true);
  Get.put(
    PosDeviceService(
      unresolvedSales: () async => Get.find<PendingSaleSyncService>().unresolvedCount.value,
      onRegistered: () => Get.find<PendingSaleSyncService>().syncNow(ignoreBackoff: true),
    ),
    permanent: true,
  );
  Get.put(IdleLockService(), permanent: true);
  Get.put(FleetService(), permanent: true).start(); // L12: heartbeat, remote sign-out, What's new
  await BuiltInTerminal.detect(); // a Sunmi / iMin terminal gets its built-in printer as a connection type; a phone stays as it was
  final printerService = Get.put(ThermalPrinterService(keepAlive: const Duration(seconds: 90)), permanent: true);
  await printerService.init();
  unawaited(printerService.warmUpPrinter()); // connect the Bluetooth printer in the background: the first label/receipt is quick
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ResponsiveSizer(
      builder: (context, orientation, screenType) {
        // G6.4: the device's Appearance choice (Settings → Appearance: System / Light / Dark, default System). Observed here, so a change
        // re-themes every open screen at once. Debug builds can still force one with THEME=light|dark.
        return Obx(() => GetMaterialApp(
          debugShowCheckedModeBanner: false,
          title: AppBrand.posName,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          translations: AppTranslations(),
          locale: Get.find<AppLocalePreference>().language.value.locale,
          fallbackLocale: AppLanguage.en.locale,
          supportedLocales: [for (final l in AppLanguage.values) l.locale],
          localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          themeMode: DebugLaunchParams.themeMode ?? Get.find<ThemePreference>().choice.value.themeMode,
          initialRoute: AppPages.initialRoute,
          getPages: AppPages.routes,
          // Clamp OS accessibility text scaling to 0.9–1.3 (G6.3: raised from 1.2 once every screen was on the design system and checked
          // at 1.3; the cap stays so extreme settings cannot break the till's dense layouts).
          builder: (context, child) {
            final mq = MediaQuery.of(context);
            return MediaQuery(
              data: mq.copyWith(
                textScaler: TextScaler.linear(
                  mq.textScaler.scale(1).clamp(0.9, kMaxTextScale),
                ),
              ),
              // Status-bar icons and clock follow the theme on EVERY screen (dark icons on the light surfaces, light icons on dark) —
              // without this, screens with no AppBar left a white clock on the cream background. An always-dark screen (InkScope with
              // lightStatusBar) sets its own, closer region and wins.
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: Theme.of(context).brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
                // Material(transparency): the status pill and the lock overlay live ABOVE the Navigator, where no Material / DefaultTextStyle exists —
                // without it their Text draws the debug yellow double underline.
                child: Material(type: MaterialType.transparency, child: DebugLaunchParams.wrapLandscape(context, PosLockOverlay(child: NetworkStatusBanner(child: child!)))),
              ),
            );
          },
        ));
      },
    );
  }
}

/// Shown instead of the app when the build's environment configuration is unacceptable (see AppEnv.validate).
class _ConfigErrorApp extends StatelessWidget {
  const _ConfigErrorApp({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Build configuration error\n\n$message', textAlign: TextAlign.center)))),
      );
}

// Kept so the Android secondary-display engine can find its entrypoint in the main library.
@pragma('vm:entry-point')
void secondDisplayEntry() => secondDisplayMain();
