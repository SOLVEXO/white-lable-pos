import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/network/api_constaints.dart';
import 'package:solvexo_pos/app/network/base_client.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// The branding endpoint's answer: [info] when it replied, [unsupported] for an older API without it (404 / 501), neither on a network failure.
class BrandingFetchResult {
  const BrandingFetchResult({this.info, this.unsupported = false});
  final StoreBrandingInfo? info;
  final bool unsupported;
}

/// A downloaded logo before it is trusted: the bytes and the response's content type.
class DownloadedLogo {
  const DownloadedLogo(this.bytes, this.contentType);
  final Uint8List bytes;
  final String? contentType;
}

/// What the server says the store looks like on its website (`GET /api/pos/store/branding/:storeId`).
class StoreBrandingInfo {
  const StoreBrandingInfo({
    required this.storeId,
    required this.displayName,
    this.logoUrl,
    this.updatedAt,
  });
  final String storeId;
  final String displayName;
  final String? logoUrl;
  final String? updatedAt;
}

/// The store's name and logo exactly as its web storefront shows them, kept on the device so every branded screen works
/// offline and on a cold start before any network call. Stale-while-revalidate: [load] shows the cache, [refresh] updates it
/// only when something changed. A failure never blocks or crashes anything — the cached branding simply stays.
///
/// Cache (keyed by store id): name, logoUrl and updatedAt in SharedPreferences, the logo file under the documents directory.
/// [clear] removes only that — never the offline sale queue or its key.
class StoreBrandingService extends GetxService {
  StoreBrandingService({
    Future<BrandingFetchResult> Function(String storeId)? fetcher,
    Future<DownloadedLogo?> Function(String url)? downloader,
    Future<Directory> Function()? directory,
    Future<String?> Function()? currentStoreId,
  }) : _fetcher = fetcher ?? _fetchFromApi,
       _downloader = downloader ?? _downloadLogo,
       _directory = directory ?? getApplicationDocumentsDirectory,
       _currentStoreId = currentStoreId ?? AppPreferences.getStoreId;

  final Future<BrandingFetchResult> Function(String) _fetcher;
  final Future<DownloadedLogo?> Function(String) _downloader;

  /// An older API answered 404 / 501: don't ask again until the next launch (silent — no toast, no log, no retry).
  bool _unsupported = false;
  final Future<Directory> Function() _directory;
  final Future<String?> Function() _currentStoreId;

  static const _metaPrefix = 'store_branding_v1:';

  /// The store this branding belongs to ('' = no store known yet → the Solvexo logo shows).
  final storeId = ''.obs;
  final storeName = ''.obs;
  final logoUrl = ''.obs;
  final Rxn<Uint8List> logoBytes = Rxn<Uint8List>();
  String _updatedAt = '';
  final Map<String, Future<void>> _refreshing = {};

  /// Null when the service isn't registered (design gallery, plain widget tests) — callers then use the Solvexo identity.
  static StoreBrandingService? get maybe =>
      Get.isRegistered<StoreBrandingService>()
      ? Get.find<StoreBrandingService>()
      : null;

  /// A web logo for the thermal receipt when the seller never uploaded a receipt logo (null when there is none or no cache yet).
  static String? get receiptFallbackLogoUrl {
    final s = maybe;
    final u = s?.logoUrl.value ?? '';
    return u.startsWith('https://') ? u : null;
  }

  Future<File> _logoFile(String id) async =>
      File('${(await _directory()).path}/store_branding_${_safe(id)}.img');
  static String _safe(String id) =>
      id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

  /// Reads the cache for the current store (call at startup after `AppPreferences.warmCache`). Never throws.
  Future<void> load() async {
    try {
      await _applyCache((await _currentStoreId()) ?? '');
    } catch (e) {
      debugPrint('branding load: $e');
    }
  }

  Future<void> _applyCache(String id) async {
    storeId.value = id;
    if (id.isEmpty) return _reset();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_metaPrefix$id');
    if (raw == null) {
      // A store we have never seen: show its name (known from sign-in) with initials until the logo arrives.
      storeName.value = (await AppPreferences.getStoreName()) ?? '';
      logoUrl.value = '';
      logoBytes.value = null;
      _updatedAt = '';
      return;
    }
    final m = jsonDecode(raw) as Map<String, dynamic>;
    storeName.value = (m['name'] as String?) ?? '';
    logoUrl.value = (m['logoUrl'] as String?) ?? '';
    _updatedAt = (m['updatedAt'] as String?) ?? '';
    Uint8List? bytes;
    try {
      final f = await _logoFile(id);
      if (await f.exists()) bytes = await f.readAsBytes();
    } catch (_) {}
    logoBytes.value = bytes;
  }

  void _reset() {
    storeName.value = '';
    logoUrl.value = '';
    logoBytes.value = null;
    _updatedAt = '';
  }

  /// The store changed: re-brand at once from that store's cache, then revalidate.
  Future<void> onStoreChanged() async {
    final id = (await _currentStoreId()) ?? '';
    await _applyCache(id);
    unawaited(refresh());
  }

  /// Fetches the branding and updates the cache only if it changed. Safe to call any time; concurrent calls for a store are merged.
  Future<void> refresh() async {
    final id = (await _currentStoreId()) ?? '';
    if (id.isEmpty || _unsupported) return;
    return _refreshing[id] ??= _refresh(id).whenComplete(() {
      _refreshing.remove(
        id,
      ); // block body: returning the removed future would make it wait on itself
    });
  }

  Future<void> _refresh(String id) async {
    try {
      final res = await _fetcher(id);
      if (res.unsupported) {
        _unsupported = true;
        return;
      }
      final info = res.info;
      if (info == null) return;
      final name = info.displayName.trim().isEmpty
          ? storeName.value
          : info.displayName.trim();
      final url = (info.logoUrl ?? '').trim();
      final stamp = info.updatedAt ?? '';
      final sameStore = storeId.value == id;
      final unchanged =
          sameStore &&
          name == storeName.value &&
          url == logoUrl.value &&
          stamp == _updatedAt &&
          (url.isEmpty || logoBytes.value != null);
      if (unchanged) return;

      // What this store already has cached (only trusted when that is what is on screen).
      final prevBytes = sameStore ? logoBytes.value : null;
      final prevUrl = sameStore ? logoUrl.value : '';
      var bytes = (url.isNotEmpty && url == prevUrl) ? prevBytes : null;
      var effUrl = url;
      var effStamp = stamp;
      if (url.isNotEmpty && bytes == null) {
        bytes = await _validLogo(await _downloader(url));
        if (bytes == null) {
          // Oversized / not an image / won't decode / offline: keep the PREVIOUS logo (or none → the initials tile). The new url is not
          // recorded, so the next refresh tries it again.
          bytes = prevBytes;
          effUrl = prevBytes == null ? '' : prevUrl;
          effStamp = '';
        }
      }
      final file = await _logoFile(id);
      if (url.isEmpty) {
        if (await file.exists()) await file.delete();
      } else if (bytes != null && bytes != prevBytes) {
        await file.writeAsBytes(bytes, flush: true);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_metaPrefix$id',
        jsonEncode({'name': name, 'logoUrl': effUrl, 'updatedAt': effStamp}),
      );
      if ((await _currentStoreId()) == id) {
        storeId.value = id;
        storeName.value = name;
        logoUrl.value = effUrl;
        _updatedAt = effStamp;
        logoBytes.value = bytes;
      }
    } catch (e) {
      debugPrint('branding refresh: $e'); // keep what is cached
    }
  }

  /// Sign-out / device reset: drops the branding cache (every store's) and what is on screen. The offline sale queue is not touched.
  Future<void> clear() async {
    _reset();
    storeId.value = '';
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k
          in prefs.getKeys().where((k) => k.startsWith(_metaPrefix)).toList()) {
        await prefs.remove(k);
      }
      final dir = await _directory();
      if (await dir.exists()) {
        await for (final f in dir.list()) {
          if (f is File &&
              f.uri.pathSegments.last.startsWith('store_branding_')) {
            await f.delete();
          }
        }
      }
    } catch (e) {
      debugPrint('branding clear: $e');
    }
  }

  static Future<BrandingFetchResult> _fetchFromApi(String storeId) async {
    try {
      final res = await BaseClient().get(
        '${ApiConstants.apiPrefix}/pos/store/branding/$storeId',
        requiresAuth: true,
        // 404 / 501 = an older API without this route: a normal answer here, so it never reaches the error interceptor (no log spam, no toast).
        validateStatus: (s) =>
            s != null && ((s >= 200 && s < 300) || s == 404 || s == 501),
        retryable: false,
      );
      final code = res.statusCode ?? 0;
      if (code == 404 || code == 501) {
        return const BrandingFetchResult(unsupported: true);
      }
      final d = res.data is Map ? (res.data as Map)['data'] : null;
      if (d is! Map) return const BrandingFetchResult();
      return BrandingFetchResult(
        info: StoreBrandingInfo(
          storeId: storeId,
          displayName: (d['displayName'] as String?) ?? '',
          logoUrl: d['logoUrl'] as String?,
          updatedAt: d['updatedAt'] as String?,
        ),
      );
    } catch (_) {
      return const BrandingFetchResult();
    }
  }

  static const maxLogoBytes = 2 * 1024 * 1024;
  static const _decodeCap =
      512; // the largest the logo is ever drawn (96 px at 3x, with room) — also bounds decode memory

  /// Trusts a download only if it is an image, at most 2 MB, and actually decodes (at a capped size). Otherwise null: the previous cache
  /// (or the initials tile) stays.
  static Future<Uint8List?> _validLogo(DownloadedLogo? d) async {
    if (d == null || d.bytes.isEmpty || d.bytes.length > maxLogoBytes) {
      return null;
    }
    final type = (d.contentType ?? '').toLowerCase();
    if (!type.startsWith('image/') || type.contains('svg')) {
      return null; // Image.memory can't draw SVG
    }
    try {
      final codec = await ui.instantiateImageCodec(
        d.bytes,
        targetWidth: _decodeCap,
      );
      final frame = await codec.getNextFrame();
      frame.image.dispose();
      codec.dispose();
      return d.bytes;
    } catch (_) {
      return null;
    }
  }

  static Future<DownloadedLogo?> _downloadLogo(String url) async {
    if (!url.startsWith('https://') && !(kDebugMode && url.startsWith('http://'))) {
      return null;
    }
    try {
      final res = await Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 10),
          responseType: ResponseType.bytes,
          maxRedirects: 3,
        ),
      ).get<List<int>>(url, options: Options(headers: {'Accept': 'image/*'}));
      final data = res.data;
      if (data == null || data.length > maxLogoBytes) return null;
      return DownloadedLogo(
        Uint8List.fromList(data),
        res.headers.value('content-type'),
      );
    } catch (_) {
      return null;
    }
  }
}
