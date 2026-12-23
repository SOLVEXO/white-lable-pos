import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/config/app_version.dart';

/// L12 — what the till tells the server about itself (fleet view) and the "What's new" list. The version is the installed app's (config/app_version.dart).

/// The heartbeat body. Nothing personal: no PIN, no token, no customer data. Location is OPT-IN and sent only when [lat]/[lng] are given.
Map<String, dynamic> heartbeatBody({required int queueSize, String? employeeName, String? osVersion, double? lat, double? lng}) => {
      'appVersion': AppVersion.version,
      'appBuild': AppVersion.build,
      'osVersion': ?osVersion,
      'queueSize': queueSize,
      'employeeName': ?employeeName,
      if (lat != null && lng != null) ...{'lat': lat, 'lng': lng},
    };

class WhatsNewNote {
  const WhatsNewNote({required this.version, required this.title, required this.items});
  final String version, title;
  final List<String> items;
  factory WhatsNewNote.fromJson(Map<String, dynamic> j) => WhatsNewNote(version: '${j['version']}', title: '${j['title']}', items: [for (final x in (j['items'] as List? ?? const [])) '$x']);
}

int compareVersions(String a, String b) {
  List<int> parts(String s) => [for (final p in s.split('+').first.split(RegExp(r'[.-]'))) int.tryParse(p) ?? 0];
  final pa = parts(a), pb = parts(b);
  for (var i = 0; i < (pa.length > pb.length ? pa.length : pb.length); i++) {
    final d = (i < pa.length ? pa[i] : 0) - (i < pb.length ? pb[i] : 0);
    if (d != 0) return d < 0 ? -1 : 1;
  }
  return 0;
}

/// Remembers the last version whose notes were shown, so "What's new" appears once after an update — never on a fresh install
/// (nothing to compare with → it only records the version) and never twice for the same version.
class WhatsNewTracker {
  WhatsNewTracker({Future<SharedPreferences> Function()? prefs, String? current}) : _prefs = prefs ?? SharedPreferences.getInstance, current = current ?? AppVersion.version;
  static const prefsKey = 'whats_new_seen_version';
  final Future<SharedPreferences> Function() _prefs;
  final String current;

  /// The version to ask the server about (notes NEWER than it), or null when nothing should be shown (fresh install / already shown).
  Future<String?> sinceToShow() async {
    final p = await _prefs();
    final seen = p.getString(prefsKey);
    if (seen == null) {
      await p.setString(prefsKey, current);
      return null;
    }
    return compareVersions(current, seen) > 0 ? seen : null;
  }

  /// Notes to show: only versions up to the installed one (a note for a later release must not appear early).
  List<WhatsNewNote> relevant(List<WhatsNewNote> all) => [for (final n in all) if (compareVersions(n.version, current) <= 0) n];

  Future<void> markShown() async => (await _prefs()).setString(prefsKey, current);
}
