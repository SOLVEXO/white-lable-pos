import 'package:package_info_plus/package_info_plus.dart';

/// G5.1 / L12: the app's version and build number. The defaults below are `pubspec.yaml`'s (`version: 1.0.4+111`; `test/app_version_test.dart` fails if
/// they disagree — bump both together); [load] replaces them at start with what the installed app really reports (package_info_plus), so the
/// About screen, the fleet heartbeat and "What's new" always show the true version, even for a build whose constants were forgotten.
abstract final class AppVersion {
  static String version = '1.0.4';
  static String build = '111';
  static String get label => '$version ($build)';

  /// Reads the installed version; keeps the defaults when the platform cannot answer (tests, desktop without info).
  static Future<void> load() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isNotEmpty) version = info.version;
      if (info.buildNumber.isNotEmpty) build = info.buildNumber;
    } catch (_) {/* keep the defaults */}
  }
}
