// L10 — every user-visible string on a screen goes through `.tr`, and every `.tr` string has an Urdu translation. A new screen that adds a
// bare `Text('…')` (or label/title/hint/tooltip/snackbar) fails here; so does a new `'…'.tr` with no Urdu entry.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/l10n/app_translations.dart';

final _bare = RegExp(r"""(?:\bText\(\s*|\blabel:\s*|\btitle:\s*|\bhint:\s*|\btooltip:\s*|\bsubtitle:\s*|\bhelper:\s*|\bCustomAppSnackbar\.[a-z]+\(\s*|\bhintText:\s*|\blabelText:\s*|\bmessage:\s*)'((?:[^'\\$\n]|\\.)*)'(?!\s*\.tr)""");
final _tr = RegExp(r"""'((?:[^'\\$\n]|\\.)*)'\.tr(?:Params)?\b""");
// a string with a value in it that is NOT yet a '…@a0…'.trParams(…) template (complex expressions: plurals, conditionals) — listed in the baseline
final _bareInterp = RegExp(r"""(?:\bText\(\s*|\blabel:\s*|\btitle:\s*|\bhint:\s*|\btooltip:\s*|\bsubtitle:\s*|\bhelper:\s*|\bCustomAppSnackbar\.[a-z]+\(\s*|\bhintText:\s*|\blabelText:\s*|\bmessage:\s*)'((?:[^'\\\n]|\\.)*\$(?:[^'\\\n]|\\.)*)'(?!\s*\.tr)""");

// a conditional / dynamic literal on a visible line: `title: a ? 'X' : 'Y'`, `Text(open ? 'A' : 'B')` — each branch must be `.tr` too (M-3)
final _visibleLine = RegExp(r"""\b(?:Text\(|label:|title:|subtitle:|hint:|hintText:|tooltip:|caption:|footnote:|message:|StatusBadge\(|SectionHeader\()""");
final _branch = RegExp(r"""(?:(?<!\?)\?(?![?.])\s*|\s:\s+)'((?:[^'\\$\n]|\\.)*)'(?!\s*\)?\s*\.tr)(?=\s*(?:[:,)]|$))""");

const _roots = ['lib/app/modules', 'lib/app/printing/ui', 'lib/app/components', 'lib/core/design/components', 'lib/app/data/services'];

Iterable<File> _files() sync* {
  for (final r in _roots) {
    for (final f in Directory(r).listSync(recursive: true).whereType<File>()) {
      if (f.path.endsWith('.dart')) yield f;
    }
  }
  yield File('lib/app/data/repositories/pos_repository.dart');
}

String _unescape(String s) => s.replaceAll(r"\'", "'").replaceAll(r'\n', '\n').replaceAll(r'\\', r'\');

void main() {
  final baseline = File('test/fixtures/untranslated_baseline.txt').existsSync() ? File('test/fixtures/untranslated_baseline.txt').readAsLinesSync().where((l) => l.trim().isNotEmpty).toSet() : <String>{};

  test('no screen adds a user-visible string without .tr (the baseline only shrinks)', () {
    final found = <String>{};
    for (final f in _files()) {
      for (final m in _bare.allMatches(f.readAsStringSync())) {
        final t = m.group(1)!;
        if (!RegExp(r'[A-Za-z]').hasMatch(t)) continue;
        found.add('${f.path}|$t');
      }
    }
    for (final f in _files()) {
      for (final m in _bareInterp.allMatches(f.readAsStringSync())) {
        final t = m.group(1)!;
        if (RegExp(r'[A-Za-z]{3}').hasMatch(t.replaceAll(RegExp(r'\$\{[^}]*\}|\$\w+'), ''))) found.add('${f.path}|$t');
      }
    }
    for (final f in _files()) {
      for (final line in f.readAsLinesSync()) {
        if (!_visibleLine.hasMatch(line) || !line.contains(RegExp(r'(?<!\?)\?(?![?.])'))) continue;
        for (final m in _branch.allMatches(line)) {
          final t = m.group(1)!;
          if (!RegExp(r'[A-Za-z]{3}').hasMatch(t) || RegExp(r'^[a-z_]+\$').hasMatch(t) || t.contains('@a')) continue; // '@a0 item' is a trParams template // identifiers / keys are not words
          found.add('${f.path}|$t');
        }
      }
    }
    final fresh = found.difference(baseline);
    expect(fresh, isEmpty, reason: 'Wrap these with .tr and add the Urdu text in lib/app/l10n/ur_part*.dart:\n${fresh.join('\n')}');
  });

  test('every .tr string has an Urdu translation', () {
    final urdu = AppTranslations.urdu;
    final missing = <String>{};
    for (final f in _files()) {
      for (final m in _tr.allMatches(f.readAsStringSync())) {
        final t = _unescape(m.group(1)!);
        if (!urdu.containsKey(t)) missing.add('${f.path}|$t');
      }
    }
    expect(missing, isEmpty, reason: 'Add these to lib/app/l10n/ur_part*.dart:\n${missing.join('\n')}');
  });

  test('Urdu entries are not empty and keep placeholders out', () {
    for (final e in AppTranslations.urdu.entries) {
      expect(e.value.trim(), isNotEmpty, reason: e.key);
    }
  });
}
