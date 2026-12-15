// Store branding: the cache (offline cold start), stale-while-revalidate refresh, store switch, clear, and the logo's fallback order.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/components/store_brand_logo.dart';
import 'package:solvexo_pos/app/data/services/store_branding_service.dart';
import 'package:solvexo_pos/core/design/design.dart';

// A valid 1x1 PNG.
final Uint8List _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

void main() {
  late Directory dir;
  late String current;
  late Map<String, StoreBrandingInfo?> server;
  late int downloads;
  bool offline = false;
  int fetches = 0;
  bool unsupported = false;
  // what the logo URL serves (hardening tests swap it)
  DownloadedLogo? Function() served = () => DownloadedLogo(_png, 'image/png');

  StoreBrandingService make() => StoreBrandingService(
    fetcher: (id) async {
      fetches++;
      if (unsupported) return const BrandingFetchResult(unsupported: true);
      return BrandingFetchResult(info: offline ? null : server[id]);
    },
    downloader: (url) async {
      downloads++;
      return offline ? null : served();
    },
    directory: () async => dir,
    currentStoreId: () async => current,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({'store_name': 'Corner Bakery'});
    dir = await Directory.systemTemp.createTemp('branding_test');
    current = 's1';
    offline = false;
    downloads = 0;
    fetches = 0;
    unsupported = false;
    served = () => DownloadedLogo(_png, 'image/png');
    server = {
      's1': const StoreBrandingInfo(
        storeId: 's1',
        displayName: 'Corner Bakery',
        logoUrl: 'https://cdn/x.png',
        updatedAt: 't1',
      ),
      's2': const StoreBrandingInfo(
        storeId: 's2',
        displayName: 'Night Owl',
        logoUrl: null,
        updatedAt: 't1',
      ),
    };
    Get.reset();
  });
  tearDown(() async {
    await dir.delete(recursive: true);
    Get.reset();
  });

  test(
    'refresh caches name, url and logo; a second refresh with no change downloads nothing',
    () async {
      final s = make();
      await s.refresh();
      expect(s.storeName.value, 'Corner Bakery');
      expect(s.logoUrl.value, 'https://cdn/x.png');
      expect(s.logoBytes.value, _png);
      expect(downloads, 1);
      await s.refresh();
      expect(downloads, 1);
      // the website changes its logo → one new download
      server['s1'] = const StoreBrandingInfo(
        storeId: 's1',
        displayName: 'Corner Bakery',
        logoUrl: 'https://cdn/y.png',
        updatedAt: 't2',
      );
      await s.refresh();
      expect(downloads, 2);
      expect(s.logoUrl.value, 'https://cdn/y.png');
    },
  );

  test(
    'offline cold start: a fresh service shows the cached logo with no network call',
    () async {
      await make().refresh();
      offline = true;
      final cold = make();
      await cold.load();
      expect(cold.storeId.value, 's1');
      expect(cold.storeName.value, 'Corner Bakery');
      expect(cold.logoBytes.value, _png);
      await cold.refresh(); // fails quietly, the cache stays
      expect(cold.logoBytes.value, _png);
      expect(cold.storeName.value, 'Corner Bakery');
    },
  );

  test(
    'a failed logo download keeps the name and retries the logo on the next refresh',
    () async {
      offline = true;
      server['s1'] = const StoreBrandingInfo(
        storeId: 's1',
        displayName: 'Corner Bakery',
        logoUrl: 'https://cdn/x.png',
        updatedAt: 't1',
      );
      final s = StoreBrandingService(
        fetcher: (id) async => BrandingFetchResult(info: server[id]),
        downloader: (_) async => null,
        directory: () async => dir,
        currentStoreId: () async => current,
      );
      await s.refresh();
      expect(s.storeName.value, 'Corner Bakery');
      expect(s.logoBytes.value, isNull);
      offline = false;
      final ok = make();
      await ok.load();
      await ok.refresh();
      expect(ok.logoBytes.value, _png);
    },
  );

  test(
    'store switch re-brands at once from that store cache, and refresh brands the new store',
    () async {
      final s = make();
      await s.refresh();
      current = 's2';
      await s.onStoreChanged();
      expect(s.storeId.value, 's2');
      expect(s.logoBytes.value, isNull); // not the previous store's logo
      await s.refresh();
      expect(s.storeName.value, 'Night Owl');
      current = 's1';
      await s.onStoreChanged();
      expect(s.storeName.value, 'Corner Bakery');
      expect(s.logoBytes.value, _png); // straight from the cache
    },
  );

  test('clear drops the branding (prefs + files) and nothing else', () async {
    final s = make();
    await s.refresh();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('pending_sales_queue', 'keep-me');
    await s.clear();
    expect(s.storeId.value, '');
    expect(s.logoBytes.value, isNull);
    expect(
      prefs.getKeys().where((k) => k.startsWith('store_branding_v1:')),
      isEmpty,
    );
    expect(prefs.getString('pending_sales_queue'), 'keep-me');
    expect(dir.listSync(), isEmpty);
  });

  test('a changed displayName or logoUrl is a change even when updatedAt did not move', () async {
    final s = make();
    await s.refresh();
    server['s1'] = const StoreBrandingInfo(storeId: 's1', displayName: 'Corner Bakery & Cafe', logoUrl: 'https://cdn/x.png', updatedAt: 't1');
    await s.refresh();
    expect(s.storeName.value, 'Corner Bakery & Cafe');
    expect(downloads, 1); // same logo: not downloaded again
    server['s1'] = const StoreBrandingInfo(storeId: 's1', displayName: 'Corner Bakery & Cafe', logoUrl: 'https://cdn/new.png', updatedAt: 't1');
    await s.refresh();
    expect(s.logoUrl.value, 'https://cdn/new.png');
    expect(downloads, 2);
    // and it survived to disk
    final cold = make();
    await cold.load();
    expect(cold.storeName.value, 'Corner Bakery & Cafe');
    expect(cold.logoUrl.value, 'https://cdn/new.png');
  });

  group('logo download hardening: a bad download keeps the previous cache', () {
    Future<StoreBrandingService> withGoodLogo() async {
      final s = make();
      await s.refresh();
      expect(s.logoBytes.value, _png);
      server['s1'] = const StoreBrandingInfo(storeId: 's1', displayName: 'Corner Bakery', logoUrl: 'https://cdn/bad.png', updatedAt: 't2');
      return s;
    }

    test('oversized (> 2 MB)', () async {
      final s = await withGoodLogo();
      served = () => DownloadedLogo(Uint8List(StoreBrandingService.maxLogoBytes + 1), 'image/png');
      await s.refresh();
      expect(s.logoBytes.value, _png);
      expect(s.logoUrl.value, 'https://cdn/x.png');
    });

    test('not an image content type (HTML error page, SVG)', () async {
      final s = await withGoodLogo();
      served = () => DownloadedLogo(_png, 'text/html');
      await s.refresh();
      expect(s.logoBytes.value, _png);
      served = () => DownloadedLogo(_png, 'image/svg+xml');
      await s.refresh();
      expect(s.logoBytes.value, _png);
    });

    test('says image/png but does not decode', () async {
      final s = await withGoodLogo();
      served = () => DownloadedLogo(Uint8List.fromList(List.filled(64, 7)), 'image/png');
      await s.refresh();
      expect(s.logoBytes.value, _png);
    });

    test('first ever logo is bad → no logo, initials tile, name still cached', () async {
      served = () => DownloadedLogo(Uint8List.fromList(List.filled(64, 7)), 'image/png');
      final s = make();
      await s.refresh();
      expect(s.storeName.value, 'Corner Bakery');
      expect(s.logoBytes.value, isNull);
    });
  });

  test('an older API (404 / 501) is a silent fallback: one request per launch, cache untouched, nothing thrown', () async {
    final s = make();
    await s.refresh();
    unsupported = true;
    fetches = 0;
    await s.refresh();
    await s.refresh();
    await s.onStoreChanged();
    await s.refresh();
    expect(fetches, 1, reason: 'asked once, then never again this launch');
    expect(s.storeName.value, 'Corner Bakery');
    expect(s.logoBytes.value, _png);
  });

  test('storeInitials', () {
    expect(storeInitials('Corner Bakery'), 'CB');
    expect(storeInitials('  kiosk '), 'K');
    expect(storeInitials(''), 'S');
  });

  group('StoreBrandLogo fallback order', () {
    Future<void> pump(WidgetTester t, StoreBrandingService? s) => t.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Center(child: StoreBrandLogo(size: 80, service: s)),
        ),
      ),
    );

    testWidgets('no service or no store → the Solvexo logo', (t) async {
      await pump(t, null);
      expect(find.byType(BrandLogo), findsOneWidget);
      final s = make();
      await pump(t, s);
      expect(find.byType(BrandLogo), findsOneWidget);
    });

    testWidgets('store known, no logo → initials tile', (t) async {
      final s = make()
        ..storeId.value = 's2'
        ..storeName.value = 'Night Owl';
      await pump(t, s);
      expect(find.byType(BrandLogo), findsNothing);
      expect(find.text('NO'), findsOneWidget);
      expect(find.bySemanticsLabel('Night Owl'), findsOneWidget);
    });

    testWidgets(
      'store with a cached logo → the logo image; no layout jump when it arrives',
      (t) async {
        final s = make()
          ..storeId.value = 's1'
          ..storeName.value = 'Corner Bakery';
        await pump(t, s);
        final before = t.getSize(find.byType(StoreBrandLogo));
        s.logoBytes.value = _png;
        await t.pump();
        expect(find.byType(Image), findsOneWidget);
        expect(find.text('CB'), findsNothing);
        expect(t.getSize(find.byType(StoreBrandLogo)), before);
      },
    );
  });
}
