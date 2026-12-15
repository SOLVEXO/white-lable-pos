// The demo tour runs on a PHONE against the API on the Mac, over the LAN. So unlike the other integration tests (localhost only), this one
// accepts a private-network address — and still refuses anything else (never production, never a public host).
import 'dart:async';

import 'package:solvexo_pos/app/network/api_constaints.dart';

/// 10.x, 172.16–31.x, 192.168.x, loopback and the Android emulator alias.
bool isPrivateApiHost(String host) {
  if (host == 'localhost' ||
      host == '::1' ||
      host.startsWith('127.') ||
      host == '10.0.2.2')
    return true;
  final p = host.split('.');
  if (p.length != 4) return false;
  final a = int.tryParse(p[0]), b = int.tryParse(p[1]);
  if (a == null || b == null) return false;
  return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final host = Uri.parse(ApiConstants.baseUrl).host;
  if (!isPrivateApiHost(host)) {
    throw StateError(
      'The demo tour must target the API on your Mac (a LAN address), but API_BASE_URL is ${ApiConstants.baseUrl}. '
      'Pass --dart-define=API_BASE_URL=http://<Mac LAN IP>:3002 (see docs/DEMO_TOUR.md).',
    );
  }
  await testMain();
}
