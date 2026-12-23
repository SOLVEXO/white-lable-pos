import 'dart:convert';

import 'package:path/path.dart';
import 'package:solvexo_pos/app/data/local/sealed_text.dart';
import 'package:solvexo_pos/app/data/models/pos/online_order_models.dart';
import 'package:sqflite/sqflite.dart';

/// One stage change made at the till, waiting to be sent. Sent oldest first, with the SAME `requestId` every time (the server applies it once).
class QueuedStage {
  const QueuedStage({required this.seq, required this.storeId, required this.orderId, required this.orderNumber, required this.stage, required this.requestId, this.collectMethod, this.reason, this.error, this.tracking});
  final int seq;
  final String storeId, orderId, orderNumber, requestId;
  final OnlineStage stage;
  final String? collectMethod, reason, error;

  /// courier name / tracking number typed when the order was marked shipped (both optional)
  final Map<String, String>? tracking;
}

/// L3 — the till's own copy of the store's online orders (viewable offline, "as of the last sync") and the stage changes made while offline.
/// Customer names, phones and addresses are personal data: every row is SEALED with the queue's AES-256-GCM key.
class OnlineOrderLocalStore {
  OnlineOrderLocalStore({this.dbPath, SealedText? sealed, DateTime Function()? clock}) : _sealed = sealed ?? SealedText(), _clock = clock ?? DateTime.now;

  static const _dbName = 'pos_online_orders.db';
  final String? dbPath;
  final SealedText _sealed;
  final DateTime Function() _clock;
  Database? _db;

  Future<Database> _open() async {
    final existing = _db;
    if (existing != null) return existing;
    final db = await openDatabase(
      dbPath ?? join(await getDatabasesPath(), _dbName),
      version: 1,
      onCreate: (db, v) async {
        await db.execute('CREATE TABLE orders (storeId TEXT NOT NULL, id TEXT NOT NULL, number TEXT NOT NULL, stage TEXT NOT NULL, updatedAt TEXT NOT NULL, enc TEXT NOT NULL, PRIMARY KEY (storeId, id))');
        await db.execute('CREATE TABLE queue (seq INTEGER PRIMARY KEY AUTOINCREMENT, storeId TEXT NOT NULL, orderId TEXT NOT NULL, requestId TEXT NOT NULL UNIQUE, enc TEXT NOT NULL, createdAt TEXT NOT NULL, error TEXT)');
        await db.execute('CREATE TABLE meta (storeId TEXT NOT NULL, k TEXT NOT NULL, v TEXT, PRIMARY KEY (storeId, k))');
      },
    );
    return _db = db;
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  Future<String?> meta(String storeId, String k) async {
    final r = await (await _open()).query('meta', columns: ['v'], where: 'storeId = ? AND k = ?', whereArgs: [storeId, k], limit: 1);
    return r.isEmpty ? null : r.first['v'] as String?;
  }

  Future<void> setMeta(String storeId, String k, String? v) async => (await _open()).insert('meta', {'storeId': storeId, 'k': k, 'v': v}, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<String?> cursor(String storeId) => meta(storeId, 'cursor');
  Future<DateTime?> syncedAt(String storeId) async => DateTime.tryParse(await meta(storeId, 'syncedAt') ?? '');

  Future<OnlineOrder?> _decode(Map<String, Object?> row) async {
    final open = await _sealed.open(row['enc'] as String);
    if (open.unreadable || open.text == null) return null;
    return OnlineOrder.fromJson(jsonDecode(open.text!) as Map<String, dynamic>);
  }

  /// Applies one delta page. A server row replaces the local one — and with it any optimistic stage of a change that has already been sent (the
  /// queued changes still waiting are re-applied on top, so the list never flickers back).
  Future<int> applyPage(String storeId, List<Map<String, dynamic>> items, {String? cursor}) async {
    final db = await _open();
    final pending = await queue(storeId);
    var n = 0;
    await db.transaction((txn) async {
      for (final j in items) {
        var o = OnlineOrder.fromJson(j);
        if (o.id == 'null') continue;
        final waiting = pending.where((q) => q.orderId == o.id && q.error == null).toList();
        if (waiting.isNotEmpty) o = o.withStage(waiting.last.stage, queued: waiting.last.stage);
        n++;
        await txn.insert('orders', {'storeId': storeId, 'id': o.id, 'number': o.orderNumber, 'stage': o.stage.wire, 'updatedAt': o.updatedAt.toUtc().toIso8601String(), 'enc': await _sealed.seal(jsonEncode(o.toJson()))}, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      if (cursor != null) await txn.insert('meta', {'storeId': storeId, 'k': 'cursor', 'v': cursor}, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('meta', {'storeId': storeId, 'k': 'syncedAt', 'v': _clock().toUtc().toIso8601String()}, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    return n;
  }

  /// Newest first.
  Future<List<OnlineOrder>> all(String storeId) async {
    final rows = await (await _open()).query('orders', where: 'storeId = ?', whereArgs: [storeId], orderBy: 'updatedAt DESC');
    return [for (final r in rows) ?await _decode(r)];
  }

  Future<OnlineOrder?> byId(String storeId, String id) async {
    final r = await (await _open()).query('orders', where: 'storeId = ? AND id = ?', whereArgs: [storeId, id], limit: 1);
    return r.isEmpty ? null : _decode(r.first);
  }

  /// By order number or the QR text (`SVXO:<number>`), case-insensitive.
  Future<OnlineOrder?> byNumber(String storeId, String ref) async {
    final n = ref.trim().replaceFirst(RegExp(r'^SVXO:', caseSensitive: false), '').toLowerCase();
    if (n.isEmpty) return null;
    final r = await (await _open()).query('orders', where: 'storeId = ? AND lower(number) = ?', whereArgs: [storeId, n], limit: 1);
    return r.isEmpty ? null : _decode(r.first);
  }

  Future<int> newCount(String storeId) async => Sqflite.firstIntValue(await (await _open()).rawQuery("SELECT COUNT(*) FROM orders WHERE storeId = ? AND stage = 'new'", [storeId])) ?? 0;

  // ── queued stage changes ───────────────────────────────────────────────────
  /// Shows the change at once on the local row and queues it. Returns the updated order (null when the order is not in the copy).
  Future<OnlineOrder?> enqueueStage(String storeId, OnlineOrder order, OnlineStage stage, {required String requestId, String? collectMethod, String? reason, Map<String, String>? tracking}) async {
    final db = await _open();
    final updated = order.withStage(stage, queued: stage, paid: collectMethod != null ? true : null);
    await db.transaction((txn) async {
      await txn.insert('queue', {
        'storeId': storeId,
        'orderId': order.id,
        'requestId': requestId,
        'enc': await _sealed.seal(jsonEncode({'stage': stage.wire, 'number': order.orderNumber, 'collect': collectMethod, 'reason': reason, if (tracking != null && tracking.isNotEmpty) 'tracking': tracking})),
        'createdAt': _clock().toUtc().toIso8601String(),
      });
      await txn.update('orders', {'stage': stage.wire, 'enc': await _sealed.seal(jsonEncode(updated.toJson()))}, where: 'storeId = ? AND id = ?', whereArgs: [storeId, order.id]);
    });
    return updated;
  }

  Future<List<QueuedStage>> queue(String storeId) async {
    final rows = await (await _open()).query('queue', where: 'storeId = ?', whereArgs: [storeId], orderBy: 'seq ASC');
    final out = <QueuedStage>[];
    for (final r in rows) {
      final open = await _sealed.open(r['enc'] as String);
      if (open.text == null) continue;
      final j = jsonDecode(open.text!) as Map<String, dynamic>;
      out.add(QueuedStage(
        seq: r['seq'] as int,
        storeId: storeId,
        orderId: r['orderId'] as String,
        orderNumber: '${j['number']}',
        stage: OnlineStageX.parse(j['stage'] as String?),
        requestId: r['requestId'] as String,
        collectMethod: j['collect'] as String?,
        reason: j['reason'] as String?,
        tracking: j['tracking'] is Map ? {for (final e in (j['tracking'] as Map).entries) '${e.key}': '${e.value}'} : null,
        error: r['error'] as String?,
      ));
    }
    return out;
  }

  Future<int> waitingCount(String storeId) async => Sqflite.firstIntValue(await (await _open()).rawQuery('SELECT COUNT(*) FROM queue WHERE storeId = ? AND error IS NULL', [storeId])) ?? 0;

  Future<void> removeQueued(int seq) async => (await _open()).delete('queue', where: 'seq = ?', whereArgs: [seq]);

  Future<void> failQueued(int seq, String error) async => (await _open()).update('queue', {'error': error}, where: 'seq = ?', whereArgs: [seq]);

  /// A refused change is dropped for good once the person has seen the message (the next pull restores the server's truth).
  Future<void> clearFailed(String storeId) async => (await _open()).delete('queue', where: 'storeId = ? AND error IS NOT NULL', whereArgs: [storeId]);

  /// Replaces one row with the server's answer to a change that was just sent.
  Future<void> putOrder(String storeId, OnlineOrder o) async => (await _open()).insert(
    'orders',
    {'storeId': storeId, 'id': o.id, 'number': o.orderNumber, 'stage': o.stage.wire, 'updatedAt': o.updatedAt.toUtc().toIso8601String(), 'enc': await _sealed.seal(jsonEncode(o.toJson()))},
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}
