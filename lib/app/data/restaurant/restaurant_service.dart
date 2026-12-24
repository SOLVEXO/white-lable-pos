import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart' show PaperSize;
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/customer_display/customer_display.dart' show DisplayTransport, newPairCode;
import 'package:solvexo_pos/app/data/customer_display/display_transports.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/restaurant/kitchen_slip.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/app/printing/printer_profile_store.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// One kitchen job as the kitchen screen sees it.
class KitchenEntry {
  KitchenEntry({required this.job, required this.state, required this.at, this.tableName = ''});
  final KitchenJob job;
  KitchenState state;
  final DateTime at;
  final String tableName;

  String get key => '${job.ticketId}|${job.station?.id}';

  Map<String, dynamic> toJson() => {...job.toJson(), 'state': state.name, 'at': at.toUtc().toIso8601String(), 'tableName': tableName};
  static KitchenEntry fromJson(Map<String, dynamic> j) {
    final kind = OrderKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => OrderKind.dineIn);
    final st = j['stationId'] == null ? null : KitchenStation(id: '${j['stationId']}', name: '${j['stationName'] ?? ''}');
    return KitchenEntry(
      job: KitchenJob(station: st, isVoid: j['void'] == true, ticketId: '${j['ticketId']}', tableId: j['tableId'] as String?, kind: kind, lines: [for (final l in (j['lines'] as List? ?? const [])) if (l is Map) (name: '${l['name']}', qty: (l['qty'] as num).toInt(), course: (l['course'] as num?)?.toInt() ?? 0, note: l['note'] as String?)]),
      state: KitchenState.values.firstWhere((s) => s.name == j['state'], orElse: () => KitchenState.newJob),
      at: DateTime.tryParse('${j['at']}')?.toLocal() ?? DateTime.now(),
      tableName: '${j['tableName'] ?? ''}',
    );
  }
}

String encodeKitchenSnapshot(List<KitchenEntry> entries, int seq) => jsonEncode({'v': 1, 'seq': seq, 'kind': 'kitchen', 'jobs': [for (final e in entries) e.toJson()]});

List<KitchenEntry>? decodeKitchenSnapshot(String raw) {
  try {
    final j = jsonDecode(raw);
    if (j is! Map || j['v'] != 1 || j['kind'] != 'kitchen') return null;
    return [for (final x in (j['jobs'] as List? ?? const [])) if (x is Map) KitchenEntry.fromJson(x.cast<String, dynamic>())];
  } catch (_) {
    return null;
  }
}

/// The 6-digit pair id of the way BACK (kitchen screen → till: "bump"). Derived, so one code pairs both directions.
String kitchenBackCode(String code) => (((int.tryParse(code) ?? 0) + 500000) % 1000000).toString().padLeft(6, '0');

/// L8 — restaurant mode on the till: the cached setup, the open tickets (kept on the device, so everything works offline), kitchen sending
/// (a slip per station printer + the kitchen screen's queue) and the hand-over of a ticket to the normal Charge flow.
class RestaurantService {
  RestaurantService({PosRepository? repository, Future<String?> Function()? storeId, PrintDispatcher? dispatcher, Future<List<PrinterProfile>> Function()? profiles})
      : _repo = repository ?? PosRepository(),
        _storeId = storeId ?? AppPreferences.getStoreId,
        _dispatcher = dispatcher,
        _profiles = profiles ?? (() => PrinterProfileStore().load());

  final PosRepository _repo;
  final Future<String?> Function() _storeId;
  PrintDispatcher? _dispatcher;
  final Future<List<PrinterProfile>> Function() _profiles;
  PrintDispatcher get dispatcher => _dispatcher ??= PrintDispatcher();

  static RestaurantService? _shared;
  static RestaurantService get shared => _shared ??= RestaurantService();
  static set shared(RestaurantService v) => _shared = v;

  final Rx<RestaurantSetup> setup = RestaurantSetup.off.obs;
  final RxList<Ticket> tickets = <Ticket>[].obs;
  final RxList<KitchenEntry> kitchen = <KitchenEntry>[].obs;
  final RxnString payingTicketId = RxnString();

  /// Where kitchen snapshots go (LAN + relay), set by the kitchen pairing screen; null = no kitchen screen paired.
  DisplayTransport? kitchenTransport;
  String kitchenCode = '';
  DateTime Function() now = DateTime.now;
  int _n = 0;

  static const _kSetup = 'restaurant_setup', _kTickets = 'restaurant_tickets', _kKitchen = 'restaurant_kitchen';

  bool get enabled => setup.value.enabled;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    try {
      final s = p.getString(_kSetup);
      if (s != null) setup.value = RestaurantSetup.fromJson((jsonDecode(s) as Map).cast<String, dynamic>());
      tickets.assignAll([for (final t in (jsonDecode(p.getString(_kTickets) ?? '[]') as List)) Ticket.fromJson((t as Map).cast<String, dynamic>())]);
      kitchen.assignAll([for (final k in (jsonDecode(p.getString(_kKitchen) ?? '[]') as List)) KitchenEntry.fromJson((k as Map).cast<String, dynamic>())]);
    } catch (_) {}
  }

  /// Reads the store's setup from the server (and keeps it for offline). false = could not reach it: the cached setup stays.
  Future<bool> refreshSetup() async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) return false;
    final s = await _repo.getRestaurantSetup(sid);
    if (s == null) return false;
    setup.value = s;
    await (await SharedPreferences.getInstance()).setString(_kSetup, jsonEncode(s.toJson()));
    return true;
  }

  Future<void> _saveTickets() async => (await SharedPreferences.getInstance()).setString(_kTickets, jsonEncode([for (final t in tickets) t.toJson()]));
  Future<void> _saveKitchen() async => (await SharedPreferences.getInstance()).setString(_kKitchen, jsonEncode([for (final k in kitchen) k.toJson()]));

  String _newId() => 'T${now().millisecondsSinceEpoch.toRadixString(36)}${_n++}';
  String _lineId() => 'L${now().microsecondsSinceEpoch.toRadixString(36)}${_n++}';

  // ── tickets ──
  List<Ticket> onTable(String tableId) => [for (final t in tickets) if (t.tableId == tableId) t];

  /// The table's first open ticket, or a new one.
  Future<Ticket> openTable(String tableId, {int guests = 1}) async {
    final ex = onTable(tableId);
    if (ex.isNotEmpty) return ex.first;
    final t = Ticket(id: _newId(), kind: OrderKind.dineIn, tableId: tableId, guests: guests);
    tickets.add(t);
    await _saveTickets();
    return t;
  }

  Future<Ticket> openQuick(OrderKind kind) async {
    final t = Ticket(id: _newId(), kind: kind);
    tickets.add(t);
    await _saveTickets();
    return t;
  }

  Ticket? byId(String id) {
    for (final t in tickets) {
      if (t.id == id) return t;
    }
    return null;
  }

  Future<void> _put(Ticket t) async {
    final i = tickets.indexWhere((x) => x.id == t.id);
    if (i >= 0) {
      tickets[i] = t;
    } else {
      tickets.add(t);
    }
    await _saveTickets();
  }

  Future<void> addLine(String ticketId, {required String productId, String? variantId, required String name, required int unitMinor, String? categoryId, int course = 0}) async {
    final t = byId(ticketId);
    if (t == null) return;
    final i = t.lines.indexWhere((l) => l.productId == productId && l.variantId == variantId && l.sentQty == 0 && l.course == course && (l.note == null || l.note!.isEmpty));
    if (i >= 0) {
      final ls = [...t.lines]..[i] = t.lines[i].copyWith(qty: t.lines[i].qty + 1);
      await _put(t.copyWith(lines: ls));
    } else {
      await _put(t.copyWith(lines: [...t.lines, TicketLine(id: _lineId(), name: name, unitMinor: unitMinor, qty: 1, categoryId: categoryId, course: course, productId: productId, variantId: variantId)]));
    }
  }

  /// Quantity change. A line the kitchen already has can only go UP, or down to what was sent (a cook is not un-cooked: voids are a manager job).
  Future<String?> setQty(String ticketId, String lineId, int qty) async {
    final t = byId(ticketId);
    final l = t?.lines.where((x) => x.id == lineId).firstOrNull;
    if (t == null || l == null) return null;
    if (qty < l.sentQty) return 'The kitchen already has @a0 of this. Ask a manager to void it.'.trParams({'a0': '${l.sentQty}'});
    final ls = qty <= 0 ? [for (final x in t.lines) if (x.id != lineId) x] : [for (final x in t.lines) x.id == lineId ? x.copyWith(qty: qty) : x];
    await _put(t.copyWith(lines: ls));
    return null;
  }

  /// FIX-4: voids [qty] units the kitchen ALREADY has. The caller has a manager's approval ([approverToken]) and a reason; this takes the units
  /// off the bill, sends a VOID slip to the line's station (printer + kitchen screen) and queues the audit entry for the server.
  /// Returns what could not be printed (the kitchen screen has it either way) — or null for a refusal (nothing sent / nothing to void).
  Future<List<String>?> voidSent(String ticketId, String lineId, int qty, {required String reasonCode, String reason = '', required String approverToken}) async {
    final t = byId(ticketId);
    final l = t?.lines.where((x) => x.id == lineId).firstOrNull;
    if (t == null || l == null || qty < 1 || l.sentQty < 1 || approverToken.isEmpty || reasonCode.isEmpty) return null;
    final n = qty > l.sentQty ? l.sentQty : qty;
    final left = l.qty - n;
    final lines = left <= 0 ? [for (final x in t.lines) if (x.id != lineId) x] : [for (final x in t.lines) x.id == lineId ? x.copyWith(qty: left, sentQty: l.sentQty - n) : x];
    await _put(t.copyWith(lines: lines));
    final station = setup.value.stationFor(l.categoryId);
    final tableName = t.tableId == null ? '' : (setup.value.table(t.tableId!)?.name ?? t.tableId!);
    final round = kitchen.where((k) => k.job.ticketId.startsWith('${t.id}#V')).length + 1;
    final job = KitchenJob(station: station, isVoid: true, ticketId: '${t.id}#V$round', tableId: t.tableId, kind: t.kind, lines: [(name: l.name, qty: n, course: l.course, note: l.note)]);
    kitchen.add(KitchenEntry(job: job, state: KitchenState.newJob, at: now(), tableName: tableName));
    final problems = <String>[];
    final err = await _print(job, tableName, await _profiles());
    if (err != null) problems.add(err);
    await _saveKitchen();
    unawaited(_publishKitchen());
    await _queueVoidAudit({'ticketId': t.id, 'item': l.name, 'qty': n, 'reasonCode': reasonCode, 'reason': reason.trim(), 'table': tableName, 'station': station?.name ?? '', 'at': now().toUtc().toIso8601String(), 'approver': approverToken});
    unawaited(flushVoidAudit());
    return problems;
  }

  static const _kVoidAudit = 'restaurant_void_audit';

  Future<void> _queueVoidAudit(Map<String, dynamic> e) async {
    final p = await SharedPreferences.getInstance();
    final list = [...(jsonDecode(p.getString(_kVoidAudit) ?? '[]') as List), e];
    await p.setString(_kVoidAudit, jsonEncode(list));
  }

  /// Audit entries still waiting for the server (a till that was offline when the void happened).
  Future<int> pendingVoidAudits() async => (jsonDecode((await SharedPreferences.getInstance()).getString(_kVoidAudit) ?? '[]') as List).length;

  /// Sends the queued void audits. An entry the server answers (done, or refused for good) is dropped; a connection problem keeps it for next time.
  bool _flushing = false;
  Future<void> flushVoidAudit() async {
    if (_flushing) return;
    _flushing = true;
    try {
      await _flushVoidAudit();
    } finally {
      _flushing = false;
    }
  }

  Future<void> _flushVoidAudit() async {
    final sid = await _storeId();
    if (sid == null || sid.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    final list = [for (final e in (jsonDecode(p.getString(_kVoidAudit) ?? '[]') as List)) (e as Map).cast<String, dynamic>()];
    final keep = <Map<String, dynamic>>[];
    for (final e in list) {
      final body = {...e}..remove('approver');
      final r = await _repo.reportKitchenVoid(sid, body, approverToken: '${e['approver']}');
      if (!r.answered) keep.add(e);
    }
    await p.setString(_kVoidAudit, jsonEncode(keep));
  }

  Future<void> setCourse(String ticketId, String lineId, int course) async {
    final t = byId(ticketId);
    if (t == null) return;
    await _put(t.copyWith(lines: [for (final x in t.lines) x.id == lineId ? x.copyWith(course: course) : x]));
  }

  Future<void> setNote(String ticketId, String lineId, String note) async {
    final t = byId(ticketId);
    if (t == null) return;
    await _put(t.copyWith(lines: [for (final x in t.lines) x.id == lineId ? x.copyWith(note: note.trim()) : x]));
  }

  Future<void> close(String ticketId) async {
    tickets.removeWhere((t) => t.id == ticketId);
    await _saveTickets();
  }

  /// Split: [qty] of a line to a new ticket on the same table.
  Future<Ticket?> split(String ticketId, String lineId, int qty) async {
    final t = byId(ticketId);
    if (t == null) return null;
    final r = TicketOps.splitLine(t, lineId, qty, newId: _newId());
    await _put(r.from);
    await _put(r.to);
    return r.to;
  }

  Future<void> merge(String intoId, String otherId) async {
    final a = byId(intoId), b = byId(otherId);
    if (a == null || b == null || a.id == b.id) return;
    await _put(TicketOps.merge(a, b));
    tickets.removeWhere((t) => t.id == otherId);
    await _saveTickets();
  }

  /// Moves a ticket to a free table (a table with another open ticket must be merged instead).
  Future<String?> moveTable(String ticketId, String tableId) async {
    final t = byId(ticketId);
    if (t == null) return null;
    if (onTable(tableId).any((x) => x.id != ticketId)) return 'That table has an open bill: merge the two instead.'.tr;
    await _put(TicketOps.moveTable(t, tableId));
    return null;
  }

  // ── kitchen ──
  /// Sends everything new (up to [upToCourse]) to the kitchen: a slip per station printer and an entry per station on the kitchen screen.
  /// Returns what could not be printed (the order is on the kitchen screen either way, and marked sent: the printer is retried with Reprint).
  Future<List<String>> sendToKitchen(String ticketId, {int upToCourse = 99}) async {
    final t = byId(ticketId);
    if (t == null) return const [];
    final r = KitchenRouter(setup.value).send(t, upToCourse: upToCourse);
    if (r.jobs.isEmpty) return const [];
    await _put(r.ticket);
    final round = kitchen.where((k) => k.job.ticketId.startsWith('${t.id}#')).length + 1;
    final tableName = t.tableId == null ? '' : (setup.value.table(t.tableId!)?.name ?? t.tableId!);
    final problems = <String>[];
    final profiles = await _profiles();
    for (final j in r.jobs) {
      final job = KitchenJob(station: j.station, ticketId: '${t.id}#$round', tableId: j.tableId, kind: j.kind, lines: j.lines);
      kitchen.add(KitchenEntry(job: job, state: KitchenState.newJob, at: now(), tableName: tableName));
      final err = await _print(job, tableName, profiles);
      if (err != null) problems.add(err);
    }
    await _saveKitchen();
    unawaited(_publishKitchen());
    return problems;
  }

  Future<String?> _print(KitchenJob job, String tableName, List<PrinterProfile> profiles, {bool reprint = false}) async {
    final pid = job.station?.id == null ? null : setup.value.stations.where((s) => s.id == job.station!.id).firstOrNull?.printerId;
    final prof = (pid == null ? null : profiles.where((p) => p.id == pid).firstOrNull) ?? profiles.where((p) => p.role == PrinterRole.kitchen).firstOrNull;
    if (prof == null) return null; // no kitchen printer set up: the kitchen screen is the channel
    final t = now();
    final lines = kitchenSlipLines(job, tableName: tableName, time: '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}', courseNames: setup.value.courses, reprint: reprint);
    final res = await dispatcher.sendWith(prof, () => kitchenSlipBytes(lines, paper: prof.widthMm <= 58 ? PaperSize.mm58 : PaperSize.mm80));
    return res.ok ? null : '${job.station?.name ?? 'Kitchen'}: ${res.error}';
  }

  Future<List<String>> reprint(String key) async {
    final e = kitchen.where((k) => k.key == key).firstOrNull;
    if (e == null) return const [];
    final err = await _print(e.job, e.tableName, await _profiles(), reprint: true);
    return [if (err != null) err];
  }

  Future<void> bump(String key) async {
    final e = kitchen.where((k) => k.key == key).firstOrNull;
    if (e == null) return;
    e.state = KitchenState.values[(e.state.index + 1).clamp(0, KitchenState.values.length - 1)];
    kitchen.refresh();
    if (e.state == KitchenState.served) kitchen.removeWhere((k) => k.state == KitchenState.served && now().difference(k.at) > const Duration(hours: 12));
    await _saveKitchen();
    unawaited(_publishKitchen());
  }

  List<KitchenEntry> openFor(String? stationId) => [for (final k in kitchen) if (k.state != KitchenState.served && (stationId == null || k.job.station?.id == stationId)) k]..sort((a, b) => a.at.compareTo(b.at));

  Future<void> _publishKitchen() async {
    final t = kitchenTransport;
    if (t == null || kitchenCode.isEmpty) return;
    try {
      await t.publish(kitchenCode, encodeKitchenSnapshot([for (final k in kitchen) if (k.state != KitchenState.served) k], now().millisecondsSinceEpoch));
    } catch (_) {}
  }

  /// A kitchen screen pressed bump on [key].
  Future<void> onBumpMessage(String raw) async {
    try {
      final j = jsonDecode(raw);
      if (j is Map && j['kind'] == 'bump' && j['key'] is String) {
        // "from" makes a bump idempotent: the same press arriving twice (LAN and relay) only moves the job once
        final e = kitchen.where((k) => k.key == j['key']).firstOrNull;
        if (e != null && (j['from'] == null || j['from'] == e.state.name)) await bump(j['key'] as String);
      }
    } catch (_) {}
  }

  Future<void> publishNow() => _publishKitchen();

  // ── kitchen screen pairing (a second device shows the kitchen queue; LAN first, the server relay as the fallback) ──
  LanDisplayHost? _kHost;
  StreamSubscription<String>? _kBack;
  final RxBool kitchenOn = false.obs;
  final RxnString kitchenLanHost = RxnString();
  final RxnInt kitchenLanPort = RxnInt();

  String get kitchenPairingUri => kitchenLanHost.value == null || kitchenLanPort.value == null ? 'solvexo-display://relay/$kitchenCode' : 'solvexo-display://${kitchenLanHost.value}:${kitchenLanPort.value}/$kitchenCode';

  Future<void> setKitchenPairing(bool on, {Random? random}) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('restaurant_kitchen_on', on);
    await _kBack?.cancel();
    _kBack = null;
    await _kHost?.stop();
    _kHost = null;
    kitchenTransport = null;
    kitchenOn.value = on;
    kitchenLanPort.value = null;
    kitchenLanHost.value = null;
    if (!on) return;
    kitchenCode = p.getString('restaurant_kitchen_code') ?? newPairCode((random ?? Random.secure()).nextInt);
    await p.setString('restaurant_kitchen_code', kitchenCode);
    final sid = await _storeId() ?? '';
    final host = LanDisplayHost(code: kitchenCode)..onMessage = (m) => unawaited(onBumpMessage(m));
    try {
      await host.start();
      _kHost = host;
      kitchenLanPort.value = host.port;
      kitchenLanHost.value = await LanDisplayHost.localAddress();
    } catch (_) {}
    final relay = RelayDisplayTransport(put: (pair, st) => _repo.publishDisplay(sid, pair, st), get: (pair, since) => _repo.pollDisplay(sid, pair, since));
    kitchenTransport = CompositeDisplayTransport([if (_kHost != null) host, relay]);
    _kBack = relay.subscribe(kitchenBackCode(kitchenCode)).listen((m) => unawaited(onBumpMessage(m)));
    unawaited(_publishKitchen());
  }

  /// Called once at start-up: brings the kitchen pairing back if it was on.
  Future<void> resume() async {
    await load();
    if ((await SharedPreferences.getInstance()).getBool('restaurant_kitchen_on') == true) await setKitchenPairing(true);
    unawaited(refreshSetup());
  }
}
