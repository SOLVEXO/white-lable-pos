import 'dart:convert';

import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/printing/labels/label_size.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// The store's label templates: kept on the device (printing works offline) and synced with the server when it has `labelTemplates`
/// (the server's list is the store's list — every till sees the same designs). A backend without the route just keeps them on this device.
class LabelTemplateStore {
  LabelTemplateStore({PosRepository? repository}) : _repo = repository ?? PosRepository();
  final PosRepository _repo;
  static const key = 'pos_label_templates_v1';

  /// The saved custom sizes of one store, on this device (a store's sizes never leak into another store's list on a shared till).
  static String sizesKey(String storeId) => 'pos_label_sizes_v1:$storeId';

  /// Never empty: the pre-made default is there until the store saves its own.
  Future<List<LabelTemplate>> load() async {
    final l = LabelTemplate.decodeList(await AppPreferences.getString(key));
    return l.isEmpty ? [LabelTemplate.builtinDefault] : _withDefault(l);
  }

  static List<LabelTemplate> _withDefault(List<LabelTemplate> l) {
    if (l.isEmpty || l.any((t) => t.isDefault)) return l;
    return [l.first.copyWith(isDefault: true), ...l.skip(1)];
  }

  static LabelTemplate defaultOf(List<LabelTemplate> l) => l.firstWhere((t) => t.isDefault, orElse: () => l.isEmpty ? LabelTemplate.builtinDefault : l.first);

  /// Pulls the store's list from the server (when it has one and is reachable) and keeps it on the device. Returns the list to use.
  Future<List<LabelTemplate>> refresh(String storeId) async {
    if (storeId.isNotEmpty && ServerCapabilities.has('labelTemplates')) {
      final remote = await _repo.getLabelTemplates(storeId);
      if (remote != null && remote.isNotEmpty) {
        await AppPreferences.setString(key, LabelTemplate.encodeList(remote));
        return _withDefault(remote);
      }
    }
    return load();
  }

  // ── saved custom label sizes ────────────────────────────────────────────────────────────────────────────────────────────

  Future<List<LabelSize>> loadSizes(String storeId) async {
    final raw = await AppPreferences.getString(sizesKey(storeId));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final d = jsonDecode(raw);
      return d is List ? [for (final x in d) if (LabelSize.fromJson(x) != null) LabelSize.fromJson(x)!] : const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _storeSizes(String storeId, List<LabelSize> l) => AppPreferences.setString(sizesKey(storeId), jsonEncode([for (final s in l) s.toJson()]));

  /// The store's sizes: the server's list when it has `labelSizes` and answers (kept on the device), otherwise the device's own list.
  Future<List<LabelSize>> refreshSizes(String storeId) async {
    if (storeId.isNotEmpty && ServerCapabilities.has('labelSizes') && ServerCapabilities.has('labelTemplates')) {
      final remote = await _repo.getLabelSizes(storeId);
      if (remote != null) {
        await _storeSizes(storeId, remote);
        return remote;
      }
    }
    return loadSizes(storeId);
  }

  /// Saves the sizes on the device, and on the server with the templates when it can. [error] is set when only the device copy was saved.
  Future<({List<LabelSize> sizes, String? error})> saveSizes(String storeId, List<LabelSize> sizes) async {
    await _storeSizes(storeId, sizes);
    if (storeId.isEmpty || !ServerCapabilities.has('labelTemplates')) return (sizes: sizes, error: 'Saved on this device only.');
    if (!ServerCapabilities.has('labelSizes')) return (sizes: sizes, error: 'Saved on this device only (the server does not store label sizes yet).');
    final r = await _repo.putLabelTemplates(storeId, (await load()).map(_serverJson).toList(), sizes: [for (final s in sizes) s.toJson()]);
    return r.success ? (sizes: sizes, error: null) : (sizes: sizes, error: 'Saved on this device only: ${r.message ?? 'the server could not be reached'}.');
  }

  /// A template as the server wants it: an older server (no `labelSizes`) only takes whole millimetres inside its old limits.
  static Map<String, dynamic> _serverJson(LabelTemplate t) {
    final j = t.toJson();
    if (!ServerCapabilities.has('labelSizes')) {
      j['widthMm'] = t.widthMm.round().clamp(15, 110);
      j['heightMm'] = t.heightMm.round().clamp(10, 200);
    }
    return j;
  }

  /// Saves on the device, then on the server. [error] is set when only the device copy was saved (offline, older server, or not allowed).
  Future<({List<LabelTemplate> templates, String? error})> save(String storeId, List<LabelTemplate> templates) async {
    final list = _withDefault(templates);
    await AppPreferences.setString(key, LabelTemplate.encodeList(list));
    if (storeId.isEmpty || !ServerCapabilities.has('labelTemplates')) return (templates: list, error: ServerCapabilities.olderServer ? 'Saved on this device only (the server does not store label templates yet).' : null);
    final r = await _repo.putLabelTemplates(storeId, list.map(_serverJson).toList());
    if (r.success) return (templates: list, error: null);
    return (templates: list, error: 'Saved on this device only: ${r.message ?? 'the server could not be reached'}.');
  }
}
