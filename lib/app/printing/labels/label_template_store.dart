import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// The store's label templates: kept on the device (printing works offline) and synced with the server when it has `labelTemplates`
/// (the server's list is the store's list — every till sees the same designs). A backend without the route just keeps them on this device.
class LabelTemplateStore {
  LabelTemplateStore({PosRepository? repository}) : _repo = repository ?? PosRepository();
  final PosRepository _repo;
  static const key = 'pos_label_templates_v1';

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

  /// Saves on the device, then on the server. [error] is set when only the device copy was saved (offline, older server, or not allowed).
  Future<({List<LabelTemplate> templates, String? error})> save(String storeId, List<LabelTemplate> templates) async {
    final list = _withDefault(templates);
    await AppPreferences.setString(key, LabelTemplate.encodeList(list));
    if (storeId.isEmpty || !ServerCapabilities.has('labelTemplates')) return (templates: list, error: ServerCapabilities.olderServer ? 'Saved on this device only (the server does not store label templates yet).' : null);
    final r = await _repo.putLabelTemplates(storeId, list.map((t) => t.toJson()).toList());
    if (r.success) return (templates: list, error: null);
    return (templates: list, error: 'Saved on this device only: ${r.message ?? 'the server could not be reached'}.');
  }
}
