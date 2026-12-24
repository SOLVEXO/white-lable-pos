import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:solvexo_pos/app/data/customer_display/customer_display.dart';

/// What a display needs to find a till: where it listens on the LAN and the 6-digit code (also the relay's pair id).
/// Shown as a QR on the till: `solvexo-display://192.168.1.20:41234/123456`; a display without a camera types the same three parts.
class DisplayPairing {
  const DisplayPairing({required this.code, this.host, this.port});
  final String code;
  final String? host;
  final int? port;

  String get uri => host == null || port == null ? 'solvexo-display://relay/$code' : 'solvexo-display://$host:$port/$code';

  static DisplayPairing? parse(String raw) {
    final t = raw.trim();
    if (RegExp(r'^\d{6}$').hasMatch(t)) return DisplayPairing(code: t); // just the code: relay only
    final u = Uri.tryParse(t);
    if (u == null || u.scheme != 'solvexo-display') return null;
    final code = u.pathSegments.isEmpty ? '' : u.pathSegments.first;
    if (!RegExp(r'^\d{6}$').hasMatch(code)) return null;
    if (u.host == 'relay' || u.host.isEmpty) return DisplayPairing(code: code);
    return DisplayPairing(code: code, host: u.host, port: u.hasPort ? u.port : null);
  }
}

/// The till as a tiny WebSocket server on the local network (dart:io only). A display connects with `?code=<pair code>`; a wrong code is refused.
/// The newest state is replayed to anyone who connects, so a display that joins mid-sale shows the cart at once.
class LanDisplayHost implements DisplayTransport {
  LanDisplayHost({this.code = ''});
  final String code;
  /// Messages a connected screen sends back (the kitchen screen's "bump"); the customer display sends none.
  void Function(String message)? onMessage;
  HttpServer? _server;
  final _sockets = <WebSocket>{};
  String? _last;

  int? get port => _server?.port;
  int get connected => _sockets.length;

  /// This device's LAN address (the first private IPv4), or null when there is none (no Wi-Fi).
  static Future<String?> localAddress() async {
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          if (!a.isLoopback) return a.address;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> start({InternetAddress? address}) async {
    if (_server != null) return;
    final s = await HttpServer.bind(address ?? InternetAddress.anyIPv4, 0);
    _server = s;
    s.listen((req) async {
      if (req.uri.queryParameters['code'] != code || !WebSocketTransformer.isUpgradeRequest(req)) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      _sockets.add(ws);
      if (_last != null) ws.add(_last!);
      ws.listen((m) {
        if (m is String) onMessage?.call(m);
      }, onDone: () => _sockets.remove(ws), onError: (_) => _sockets.remove(ws), cancelOnError: true);
    }, onError: (_) {});
  }

  Future<void> stop() async {
    for (final w in _sockets.toList()) {
      await w.close();
    }
    _sockets.clear();
    await _server?.close(force: true);
    _server = null;
  }

  @override
  Future<void> publish(String pairCode, String message) async {
    _last = message;
    for (final w in _sockets.toList()) {
      try {
        w.add(message);
      } catch (_) {
        _sockets.remove(w);
      }
    }
  }

  @override
  Stream<String> subscribe(String pairCode) => const Stream.empty();
}

/// The display's LAN side: connects to the till and re-connects (every 2 s) when the Wi-Fi blips. Messages in; nothing out.
class LanDisplayClient implements DisplayTransport {
  LanDisplayClient({required this.host, required this.port});
  final String host;
  final int port;
  WebSocket? _ws;

  /// Sends to the till over the open socket (false = not connected right now).
  bool send(String message) {
    try {
      _ws?.add(message);
      return _ws != null;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> publish(String pairCode, String message) async {}

  @override
  Stream<String> subscribe(String pairCode) {
    final out = StreamController<String>();
    WebSocket? ws;
    var closed = false;
    Future<void> connect() async {
      while (!closed) {
        try {
          ws = await WebSocket.connect('ws://$host:$port/?code=$pairCode').timeout(const Duration(seconds: 4));
          _ws = ws;
          final done = Completer<void>();
          ws!.listen((m) {
            if (m is String) out.add(m);
          }, onDone: done.complete, onError: (_) => done.complete(), cancelOnError: true);
          await done.future;
          _ws = null;
        } catch (e) {
          debugPrint('display lan: $e');
        }
        if (!closed) await Future<void>.delayed(const Duration(seconds: 2));
      }
    }

    out.onListen = () => unawaited(connect());
    out.onCancel = () async {
      closed = true;
      await ws?.close();
    };
    return out.stream;
  }
}

/// The server relay: [put] sends the newest state, [get] long-polls for a newer one (both are the till's / display's own repository calls).
class RelayDisplayTransport implements DisplayTransport {
  RelayDisplayTransport({required this.put, required this.get, this.pause = const Duration(seconds: 3)});
  final Future<bool> Function(String pairCode, String state) put;
  final Future<({bool ok, String? state})> Function(String pairCode, int since) get;
  final Duration pause;

  @override
  Future<void> publish(String pairCode, String message) async {
    await put(pairCode, message);
  }

  @override
  Stream<String> subscribe(String pairCode) {
    final out = StreamController<String>();
    var closed = false;
    Future<void> loop() async {
      var since = 0;
      while (!closed) {
        final r = await get(pairCode, since);
        if (closed) break;
        final s = r.state;
        if (s != null) {
          out.add(s);
          since = CustomerDisplayState.decode(s)?.seq ?? since;
        } else {
          // offline / error: back off; an empty answer (the server's wait ended): a short breath so we never spin
          await Future<void>.delayed(r.ok ? const Duration(milliseconds: 50) : pause);
        }
      }
    }

    out.onListen = () => unawaited(loop());
    out.onCancel = () => closed = true;
    return out.stream;
  }
}

/// Publishes to every transport at once (LAN and relay); a failing one never affects the others.
class CompositeDisplayTransport implements DisplayTransport {
  CompositeDisplayTransport(this.parts);
  final List<DisplayTransport> parts;
  @override
  Future<void> publish(String pairCode, String message) async {
    await Future.wait([for (final p in parts) p.publish(pairCode, message).catchError((_) {})]);
  }

  /// Merges every transport's messages (the receiver drops duplicates / older ones by seq).
  @override
  Stream<String> subscribe(String pairCode) {
    final out = StreamController<String>();
    final subs = <StreamSubscription<String>>[];
    out.onListen = () {
      for (final p in parts) {
        subs.add(p.subscribe(pairCode).listen(out.add, onError: (_) {}));
      }
    };
    out.onCancel = () async {
      for (final s in subs) {
        await s.cancel();
      }
    };
    return out.stream;
  }
}

/// A display state's age-safe JSON must also survive being logged: this is just a size guard for the relay (16 KB).
bool fitsRelay(String message) => utf8.encode(message).length <= 16 * 1024;
