import 'dart:convert';

import 'package:path/path.dart';
import 'package:solvexo_pos/app/data/local/sealed_text.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_customer_models.dart';
import 'package:sqflite/sqflite.dart';

/// L2.1 — the till's own copy of the store's customers, so a customer can be found and put on a sale without the server, and a new one can be
/// added at the counter and reach the server later.
///
/// Names, phones and e-mails are personal data: every row is SEALED (AES-256-GCM, the queue's key) — nothing readable sits in the file. Search is
/// done over the decrypted rows in memory (a store's customers are thousands, not millions), kept for the life of this object.
///
/// What it holds:
///  * `customers` — the delta-synced directory (name, phone, e-mail, price book, LAST-KNOWN credit balance and points as of the last sync).
///  * `pending` — customers added while offline (id `local:<uuid>`), pushed by [CustomerSyncService]; the server dedupes by phone. Once pushed, the
///    local id keeps pointing at the server's id so a sale queued with the local id is rewritten on its way out.
/// Spending store credit or points is NEVER decided from this copy — those stay online checks on the server.
class CustomerLocalStore {
  CustomerLocalStore({this.dbPath, SealedText? sealed, DateTime Function()? clock}) : _sealed = sealed ?? SealedText(), _clock = clock ?? DateTime.now;

  static const _dbName = 'pos_customers_cache.db';
  static const localPrefix = 'local:';
  static bool isLocalId(String? id) => id != null && id.startsWith(localPrefix);

  final String? dbPath;
  final SealedText _sealed;
  final DateTime Function() _clock;
  Database? _db;
  final _mem = <String, Map<String, PosCustomer>>{}; // storeId → id → customer (decrypted, lazily filled)

  Future<Database> _open() async {
    final existing = _db;
    if (existing != null) return existing;
    final path = dbPath ?? join(await getDatabasesPath(), _dbName);
    final db = await openDatabase(
      path,
      version: 1,
      onCreate: (db, v) async {
        await db.execute('CREATE TABLE customers (storeId TEXT NOT NULL, id TEXT NOT NULL, enc TEXT NOT NULL, PRIMARY KEY (storeId, id))');
        await db.execute('CREATE TABLE pending (localId TEXT PRIMARY KEY, storeId TEXT NOT NULL, enc TEXT NOT NULL, createdAt TEXT NOT NULL, serverId TEXT, error TEXT)');
        await db.execute('CREATE TABLE meta (storeId TEXT NOT NULL, k TEXT NOT NULL, v TEXT, PRIMARY KEY (storeId, k))');
      },
    );
    _db = db;
    return db;
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
    _mem.clear();
  }

  Future<String?> meta(String storeId, String k) async {
    final r = await (await _open()).query('meta', columns: ['v'], where: 'storeId = ? AND k = ?', whereArgs: [storeId, k], limit: 1);
    return r.isEmpty ? null : r.first['v'] as String?;
  }

  Future<void> setMeta(String storeId, String k, String? v) async =>
      (await _open()).insert('meta', {'storeId': storeId, 'k': k, 'v': v}, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<String?> cursor(String storeId) => meta(storeId, 'cursor');

  /// When the directory was last brought up to date (null = never).
  Future<DateTime?> syncedAt(String storeId) async => DateTime.tryParse(await meta(storeId, 'syncedAt') ?? '');

  Future<Map<String, PosCustomer>> _all(String storeId) async {
    final cached = _mem[storeId];
    if (cached != null) return cached;
    final rows = await (await _open()).query('customers', columns: ['id', 'enc'], where: 'storeId = ?', whereArgs: [storeId]);
    final out = <String, PosCustomer>{};
    for (final r in rows) {
      final open = await _sealed.open(r['enc'] as String);
      if (open.unreadable || open.text == null) continue; // damaged / key lost: skipped, the next full sync brings it back
      out[r['id'] as String] = PosCustomer.fromJson(jsonDecode(open.text!) as Map<String, dynamic>);
    }
    return _mem[storeId] = out;
  }

  /// Applies one delta page (the server's `items`): upserts, and drops tombstones (`deleted: true`). Returns how many rows changed.
  Future<int> applyPage(String storeId, List<Map<String, dynamic>> items, {String? cursor}) async {
    final mem = await _all(storeId);
    final db = await _open();
    var n = 0;
    await db.transaction((txn) async {
      for (final j in items) {
        final id = '${j['id']}';
        if (id.isEmpty) continue;
        n++;
        if (j['deleted'] == true) {
          await txn.delete('customers', where: 'storeId = ? AND id = ?', whereArgs: [storeId, id]);
          mem.remove(id);
          continue;
        }
        final c = PosCustomer.fromJson({...j, 'kind': 'pos', 'linkedUserId': j['linkedUserId'] ?? j['userId']});
        await txn.insert('customers', {'storeId': storeId, 'id': id, 'enc': await _sealed.seal(jsonEncode({...c.toJson(), 'priceBookId': c.priceBookId}))}, conflictAlgorithm: ConflictAlgorithm.replace);
        mem[id] = c;
      }
      if (cursor != null) await txn.insert('meta', {'storeId': storeId, 'k': 'cursor', 'v': cursor}, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('meta', {'storeId': storeId, 'k': 'syncedAt', 'v': _clock().toUtc().toIso8601String()}, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    return n;
  }

  Future<int> count(String storeId) async => (await _all(storeId)).length;

  /// Name / phone / e-mail search over the synced directory AND the customers waiting to be sent (those first). Empty [q] = the newest few.
  Future<List<PosCustomer>> search(String storeId, String q, {int limit = 20}) async {
    final term = q.trim().toLowerCase();
    final digits = term.replaceAll(RegExp(r'[\s()-]'), '');
    bool hit(PosCustomer c) =>
        term.isEmpty ||
        c.name.toLowerCase().contains(term) ||
        (c.email ?? '').toLowerCase().contains(term) ||
        (digits.length >= 2 && (c.phone ?? '').replaceAll(RegExp(r'[\s()-]'), '').contains(digits));
    final pend = [for (final p in await pendingCustomers(storeId)) if (hit(p)) p];
    final synced = (await _all(storeId)).values.where(hit).toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return [...pend, ...synced].take(limit).toList();
  }

  Future<PosCustomer?> byId(String storeId, String id) async {
    if (isLocalId(id)) {
      for (final p in await pendingCustomers(storeId)) {
        if (p.id == id) return p;
      }
      final sid = await serverIdFor(id);
      return sid == null ? null : (await _all(storeId))[sid];
    }
    return (await _all(storeId))[id];
  }

  // ── customers added offline ─────────────────────────────────────────────────────────────────────────────────────

  static String _phoneKey(String? p) => (p ?? '').replaceAll(RegExp(r'[\s()-]'), '');

  /// Adds a customer on this till. The same phone as one already known (synced or waiting) returns THAT customer (`existing: true`) — the server
  /// dedupes by phone too, so the two always agree.
  Future<PosCustomer> queueNew(String storeId, Map<String, dynamic> fields, {String Function()? newId}) async {
    final phone = _phoneKey(fields['phone'] as String?);
    if (phone.isNotEmpty) {
      for (final c in [...await pendingCustomers(storeId), ...(await _all(storeId)).values]) {
        if (_phoneKey(c.phone) == phone) return PosCustomer.fromJson({...c.toJson(), 'existing': true});
      }
    }
    final localId = newId?.call() ?? '$localPrefix${_clock().microsecondsSinceEpoch}-${(fields['name'] as String? ?? '').hashCode.toUnsigned(20)}';
    final c = PosCustomer(
      id: localId,
      kind: 'pos',
      name: (fields['name'] as String? ?? '').trim(),
      phone: phone.isEmpty ? null : phone,
      email: _blank(fields['email']),
      address: _blank(fields['address']),
      ntn: _blank(fields['ntn']),
      cnic: _blank(fields['cnic']),
      registrationType: _blank(fields['registrationType']),
      group: _blank(fields['group']),
      notes: _blank(fields['notes']),
      marketingConsent: fields['marketingConsent'] == true,
    );
    await (await _open()).insert('pending', {
      'localId': localId,
      'storeId': storeId,
      'enc': await _sealed.seal(jsonEncode({...c.toJson(), 'fields': fields})),
      'createdAt': _clock().toUtc().toIso8601String(),
    });
    return c;
  }

  static String? _blank(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

  /// The fields of every customer still to be sent, oldest first: (localId, fields as the create endpoint takes them).
  Future<List<({String localId, Map<String, dynamic> fields})>> unsent(String storeId) async {
    final rows = await (await _open()).query('pending', where: 'storeId = ? AND serverId IS NULL', whereArgs: [storeId], orderBy: 'createdAt ASC, rowid ASC');
    final out = <({String localId, Map<String, dynamic> fields})>[];
    for (final r in rows) {
      final open = await _sealed.open(r['enc'] as String);
      if (open.unreadable || open.text == null) continue;
      out.add((localId: r['localId'] as String, fields: ((jsonDecode(open.text!) as Map)['fields'] as Map).cast<String, dynamic>()));
    }
    return out;
  }

  /// Waiting customers as the picker shows them.
  Future<List<PosCustomer>> pendingCustomers(String storeId) async {
    final rows = await (await _open()).query('pending', where: 'storeId = ? AND serverId IS NULL', whereArgs: [storeId], orderBy: 'createdAt DESC, rowid DESC');
    final out = <PosCustomer>[];
    for (final r in rows) {
      final open = await _sealed.open(r['enc'] as String);
      if (open.unreadable || open.text == null) continue;
      out.add(PosCustomer.fromJson((jsonDecode(open.text!) as Map).cast<String, dynamic>()));
    }
    return out;
  }

  Future<int> pendingCount(String storeId) async => Sqflite.firstIntValue(await (await _open()).rawQuery('SELECT COUNT(*) FROM pending WHERE storeId = ? AND serverId IS NULL', [storeId])) ?? 0;

  /// The server made (or already had) this customer: remember its id, so a queued sale that names the local id is rewritten, and show it in the directory.
  Future<void> markSent(String storeId, String localId, PosCustomer server) async {
    final db = await _open();
    await db.update('pending', {'serverId': server.id, 'error': null}, where: 'localId = ?', whereArgs: [localId]);
    await applyPage(storeId, [server.toJson()]);
  }

  Future<void> markError(String localId, String message) async => (await _open()).update('pending', {'error': message}, where: 'localId = ?', whereArgs: [localId]);

  /// The server answered a definite "no" to this customer (bad phone …): it will never get a server id.
  Future<bool> isRejected(String localId) async {
    final r = await (await _open()).query('pending', columns: ['error', 'serverId'], where: 'localId = ?', whereArgs: [localId], limit: 1);
    return r.isNotEmpty && r.first['serverId'] == null && (r.first['error'] as String?) != null;
  }

  /// The server's id for a customer added on this till (null while it is still waiting).
  Future<String?> serverIdFor(String localId) async {
    final r = await (await _open()).query('pending', columns: ['serverId'], where: 'localId = ?', whereArgs: [localId], limit: 1);
    return r.isEmpty ? null : r.first['serverId'] as String?;
  }
}
