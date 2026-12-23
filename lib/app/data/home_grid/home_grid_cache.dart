import 'dart:convert';

import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/home_grid/home_grid.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// L6 — the store's home grid kept on the till: shown from the cache when offline; a manager's edit is saved to the server first and only
/// then replaces the cache (so two tills never disagree about who saved last without the server's say).
class HomeGridCache {
  HomeGridCache({PosRepository? repository, Future<String?> Function()? storeId}) : _repo = repository ?? PosRepository(), _storeId = storeId ?? AppPreferences.getStoreId;
  final PosRepository _repo;
  final Future<String?> Function() _storeId;

  static HomeGridCache? _shared;
  static HomeGridCache get shared => _shared ??= HomeGridCache();
  static set shared(HomeGridCache v) => _shared = v;

  final Rx<HomeGrid> grid = HomeGrid.empty.obs;

  static String _key(String s) => 'home_grid:$s';

  Future<void> loadLocal() async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) return;
    final raw = (await SharedPreferences.getInstance()).getString(_key(sid));
    if (raw == null) return;
    try {
      grid.value = HomeGrid.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
    } catch (_) {}
  }

  /// false = could not read (offline / older backend): the cached grid stays.
  Future<bool> refresh() async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) return false;
    final g = await _repo.getHomeGrid(sid);
    if (g == null) return false;
    await _store(sid, g);
    return true;
  }

  Future<void> _store(String sid, HomeGrid g) async {
    grid.value = g;
    await (await SharedPreferences.getInstance()).setString(_key(sid), jsonEncode(g.toJson()));
  }

  /// Manager edit: server first. Returns an error message, or null when saved.
  Future<String?> save(HomeGrid next) async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) return 'No store selected'.tr;
    final r = await _repo.putHomeGrid(sid, next);
    if (!r.success) return r.message ?? 'Could not save — check the connection and try again.'.tr;
    await _store(sid, next);
    return null;
  }

  Future<List<HomeTile>?> suggestions() async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) return null;
    return _repo.homeGridSuggestions(sid);
  }
}
