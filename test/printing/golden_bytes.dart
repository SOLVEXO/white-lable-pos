import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Printable bytes as text, everything else as `\xNN`, one `\n`-terminated command per line for the text languages — readable diffs.
String dumpBytes(List<int> bytes) {
  final b = StringBuffer();
  for (final v in bytes) {
    if (v == 0x0A) {
      b.write('\\n\n');
    } else if (v == 0x0D) {
      b.write('\\r');
    } else if (v >= 32 && v < 127 && v != 0x5C) {
      b.writeCharCode(v);
    } else {
      b.write('\\x${v.toRadixString(16).padLeft(2, '0')}');
    }
  }
  return b.toString();
}

/// Compares [bytes] to test/golden_printing/[name].txt. Run with UPDATE_GOLDEN=1 to (re)write the file, then review the diff.
void expectGoldenBytes(String name, List<int> bytes) {
  final f = File('test/golden_printing/$name.txt');
  final actual = dumpBytes(bytes);
  if (Platform.environment['UPDATE_GOLDEN'] == '1') {
    f.writeAsStringSync(actual);
    return;
  }
  expect(f.existsSync(), isTrue, reason: 'missing golden $name — run with UPDATE_GOLDEN=1');
  expect(actual, f.readAsStringSync(), reason: 'bytes of $name changed');
}

/// 64-bit FNV-1a of the bits, hex.
String bitsDigest(List<int> bits) {
  var h = 0xcbf29ce484222325;
  for (final b in bits) {
    h = ((h ^ b) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return h.toUnsigned(64).toRadixString(16).padLeft(16, '0');
}
