import 'dart:async';
import 'dart:convert';

import 'package:solvexo_pos/app/data/customer_display/customer_display.dart' show DisplayTransport;
import 'package:solvexo_pos/app/data/customer_display/display_transports.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant_service.dart';

/// What a kitchen screen needs: the queue (newest snapshot) and a way to bump a job. Two sources: this till ([LocalKitchenFeed]) or another
/// device over the LAN / the relay ([RemoteKitchenFeed]).
abstract class KitchenFeed {
  Stream<List<KitchenEntry>> get entries;
  List<KitchenEntry> get current;
  Future<void> bump(String key);
  Future<void> dispose();
}

class LocalKitchenFeed implements KitchenFeed {
  LocalKitchenFeed(this.service);
  final RestaurantService service;
  @override
  Stream<List<KitchenEntry>> get entries => service.kitchen.stream.map((_) => current);
  @override
  List<KitchenEntry> get current => service.openFor(null);
  @override
  Future<void> bump(String key) => service.bump(key);
  @override
  Future<void> dispose() async {}
}

/// A kitchen tablet. States come in as snapshots (newest wins — the seq is the till's clock, so a restarted till still wins); a bump goes back
/// over the LAN socket when there is one, and always also through the relay's back channel.
class RemoteKitchenFeed implements KitchenFeed {
  RemoteKitchenFeed({required DisplayTransport incoming, required this.code, this.lan, this.sendRelay}) {
    _sub = incoming.subscribe(code).listen((raw) {
      final seq = _seqOf(raw);
      final list = decodeKitchenSnapshot(raw);
      if (list == null || seq <= _seq) return;
      _seq = seq;
      _current = list;
      _out.add(list);
    });
  }
  final String code;
  final LanDisplayClient? lan;
  final Future<void> Function(String backCode, String message)? sendRelay;
  late final StreamSubscription<String> _sub;
  final _out = StreamController<List<KitchenEntry>>.broadcast();
  List<KitchenEntry> _current = const [];
  int _seq = 0;

  static int _seqOf(String raw) {
    try {
      return ((jsonDecode(raw) as Map)['seq'] as num).toInt();
    } catch (_) {
      return 0;
    }
  }

  @override
  Stream<List<KitchenEntry>> get entries => _out.stream;
  @override
  List<KitchenEntry> get current => _current;

  @override
  Future<void> bump(String key) async {
    final from = _current.where((e) => e.key == key).firstOrNull?.state.name;
    final m = jsonEncode({'v': 1, 'seq': DateTime.now().millisecondsSinceEpoch, 'kind': 'bump', 'key': key, 'from': from});
    if (!(lan?.send(m) ?? false)) await sendRelay?.call(kitchenBackCode(code), m); // LAN first; the relay only when the socket is down
  }

  @override
  Future<void> dispose() async {
    await _sub.cancel();
    await _out.close();
  }
}
