import 'dart:convert';

import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/scale/scale_barcode.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// L7 — the store's scale label rules, kept on the device so a label scan is read with no network. Falls back to the defaults (21 price /
/// 22 weight) until the store has its own.
class ScaleRulesCache {
  ScaleRulesCache({PosRepository? repository, Future<String?> Function()? storeId}) : _repo = repository ?? PosRepository(), _storeId = storeId ?? AppPreferences.getStoreId;
  final PosRepository _repo;
  final Future<String?> Function() _storeId;

  static ScaleRulesCache? _shared;
  static ScaleRulesCache get shared => _shared ??= ScaleRulesCache();
  static set shared(ScaleRulesCache v) => _shared = v;

  final RxList<ScaleRule> rules = <ScaleRule>[...ScaleRule.defaults].obs;
  final RxList<({String sku, String barcode})> collisions = <({String sku, String barcode})>[].obs;
  final RxBool isDefault = true.obs;

  static String _key(String s) => 'scale_rules:$s';

  Future<void> loadLocal() async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) return;
    final raw = (await SharedPreferences.getInstance()).getString(_key(sid));
    if (raw == null) return;
    try {
      final list = [for (final r in jsonDecode(raw) as List) ScaleRule.fromJson((r as Map).cast<String, dynamic>())];
      if (list.isNotEmpty) {
        rules.assignAll(list);
        isDefault.value = false;
      }
    } catch (_) {}
  }

  /// Reads the server's rules (and the collision report). Returns false when the server could not be reached.
  Future<bool> refresh() async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) return false;
    final r = await _repo.getScale(sid);
    if (r == null) return false;
    final parsed = [for (final x in r.rules) ScaleRule.fromJson(x)];
    if (parsed.isNotEmpty) rules.assignAll(parsed);
    isDefault.value = r.isDefault;
    collisions.assignAll(r.collisions);
    final p = await SharedPreferences.getInstance();
    if (r.isDefault) {
      await p.remove(_key(sid));
    } else {
      await p.setString(_key(sid), jsonEncode(r.rules));
    }
    return true;
  }

  ScaleBarcodeParser get parser => ScaleBarcodeParser(rules: rules.toList());
}
