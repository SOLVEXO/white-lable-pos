import 'dart:convert';

import 'package:path/path.dart';
import 'package:solvexo_pos/app/data/models/pos/catalog_delta_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_catalog_admin_models.dart' show PriceBook;
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:sqflite/sqflite.dart';

/// L1 — the till's own copy of the store's catalogue, kept current by delta sync (see [CatalogSyncService]). Selling reads ONLY this; the
/// network never sits between a cashier and a product. One SQLite file, three tables: products, variants (JSON as the server sent them, plus
/// the columns we search by) and a tiny meta table (`updatedSince`, last full pass). Nothing sensitive: no costs, no customer data.
class CatalogLocalStore {
  CatalogLocalStore({Database? database, this.dbPath}) : _db = database;

  static const _dbName = 'pos_catalog_cache.db';
  final String? dbPath;
  Database? _db;

  Future<Database> _open() async {
    final existing = _db;
    if (existing != null) return existing;
    final path = dbPath ?? join(await getDatabasesPath(), _dbName);
    final db = await openDatabase(
      path,
      version: 2,
      onUpgrade: (db, from, to) async {
        if (from < 2) await _createPricing(db);
      },
      onCreate: (db, v) async {
        await _createPricing(db);
        await db.execute('CREATE TABLE products (storeId TEXT NOT NULL, productId TEXT NOT NULL, name TEXT NOT NULL, nameLc TEXT NOT NULL, categoryId TEXT, json TEXT NOT NULL, PRIMARY KEY (storeId, productId))');
        await db.execute('CREATE TABLE variants (storeId TEXT NOT NULL, variantId TEXT NOT NULL, productId TEXT NOT NULL, sku TEXT, barcode TEXT, json TEXT NOT NULL, PRIMARY KEY (storeId, variantId))');
        await db.execute('CREATE INDEX idx_variants_product ON variants (storeId, productId)');
        await db.execute('CREATE INDEX idx_variants_barcode ON variants (storeId, barcode)');
        await db.execute('CREATE TABLE meta (storeId TEXT NOT NULL, k TEXT NOT NULL, v TEXT, PRIMARY KEY (storeId, k))');
      },
    );
    _db = db;
    return db;
  }

  /// L1.1: the price books (JSON as the server sent them) and the customer → price-book assignments.
  static Future<void> _createPricing(Database db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS price_books (storeId TEXT NOT NULL, bookId TEXT NOT NULL, json TEXT NOT NULL, PRIMARY KEY (storeId, bookId))');
    await db.execute('CREATE TABLE IF NOT EXISTS customer_books (storeId TEXT NOT NULL, customerId TEXT NOT NULL, bookId TEXT NOT NULL, PRIMARY KEY (storeId, customerId))');
  }

  /// Applies one pricing page in ONE transaction. A customer whose `priceBookId` is null loses the assignment.
  Future<int> applyPricing(String storeId, PricingDeltaPage page) async {
    final db = await _open();
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final b in page.books) {
        batch.insert('price_books', {'storeId': storeId, 'bookId': '${b['id']}', 'json': jsonEncode(b)}, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final c in page.customers) {
        if (c.priceBookId == null) {
          batch.delete('customer_books', where: 'storeId = ? AND customerId = ?', whereArgs: [storeId, c.id]);
        } else {
          batch.insert('customer_books', {'storeId': storeId, 'customerId': c.id, 'bookId': c.priceBookId}, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      await batch.commit(noResult: true);
    });
    return page.books.length + page.customers.length;
  }

  Future<List<PriceBook>> loadBooks(String storeId) async {
    final rows = await (await _open()).query('price_books', columns: ['json'], where: 'storeId = ?', whereArgs: [storeId]);
    return [for (final r in rows) PriceBook.fromJson(jsonDecode(r['json'] as String) as Map<String, dynamic>)];
  }

  Future<String?> customerBookId(String storeId, String customerId) async {
    final r = await (await _open()).query('customer_books', columns: ['bookId'], where: 'storeId = ? AND customerId = ?', whereArgs: [storeId, customerId], limit: 1);
    return r.isEmpty ? null : r.first['bookId'] as String?;
  }

  Future<String?> meta(String storeId, String key) async {
    final r = await (await _open()).query('meta', columns: ['v'], where: 'storeId = ? AND k = ?', whereArgs: [storeId, key], limit: 1);
    return r.isEmpty ? null : r.first['v'] as String?;
  }

  Future<void> setMeta(String storeId, String key, String? value) async {
    await (await _open()).insert('meta', {'storeId': storeId, 'k': key, 'v': value}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Applies one delta page in ONE transaction (a kill in the middle leaves the previous consistent state). Returns how many rows changed.
  Future<int> applyPage(String storeId, CatalogDeltaPage page) async {
    final db = await _open();
    var changed = 0;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final p in page.products) {
        final id = '${p['productId']}';
        final name = '${p['name'] ?? ''}';
        batch.insert('products', {'storeId': storeId, 'productId': id, 'name': name, 'nameLc': name.toLowerCase(), 'categoryId': '${p['categoryId'] ?? ''}', 'json': jsonEncode(p)}, conflictAlgorithm: ConflictAlgorithm.replace);
        changed++;
      }
      for (final v in page.variants) {
        batch.insert(
          'variants',
          {'storeId': storeId, 'variantId': '${v['variantId']}', 'productId': '${v['productId']}', 'sku': v['sku'] as String?, 'barcode': v['barcode'] as String?, 'json': jsonEncode(v)},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        changed++;
      }
      for (final id in page.deletedVariantIds) {
        batch.delete('variants', where: 'storeId = ? AND variantId = ?', whereArgs: [storeId, id]);
        changed++;
      }
      for (final id in page.deletedProductIds) {
        batch.delete('products', where: 'storeId = ? AND productId = ?', whereArgs: [storeId, id]);
        batch.delete('variants', where: 'storeId = ? AND productId = ?', whereArgs: [storeId, id]);
        changed++;
      }
      await batch.commit(noResult: true);
    });
    return changed;
  }

  Future<int> productCount(String storeId) async => Sqflite.firstIntValue(await (await _open()).rawQuery('SELECT COUNT(*) FROM products WHERE storeId = ?', [storeId])) ?? 0;

  /// Every sellable product (name order) with its variants. [stockTaken] = units of unsynced local sales per variant, deducted from tracked stock.
  Future<List<PosProductModel>> loadAll(String storeId, {Map<String, int> stockTaken = const {}}) => _load(storeId, where: '', args: const [], stockTaken: stockTaken);

  Future<List<PosProductModel>> loadByProductIds(String storeId, Iterable<String> ids, {Map<String, int> stockTaken = const {}}) async {
    final list = ids.toList();
    if (list.isEmpty) return const [];
    return _load(storeId, where: ' AND productId IN (${List.filled(list.length, '?').join(',')})', args: list, stockTaken: stockTaken);
  }

  Future<List<PosProductModel>> _load(String storeId, {required String where, required List<Object?> args, required Map<String, int> stockTaken}) async {
    final db = await _open();
    final prods = await db.rawQuery('SELECT json FROM products WHERE storeId = ?$where ORDER BY nameLc ASC', [storeId, ...args]);
    if (prods.isEmpty) return const [];
    final vrows = await db.rawQuery('SELECT productId, json FROM variants WHERE storeId = ?$where', [storeId, ...args]);
    final byProduct = <String, List<PosProductVariant>>{};
    for (final r in vrows) {
      final j = jsonDecode(r['json'] as String) as Map<String, dynamic>;
      var v = PosProductVariant.fromJson(j);
      final taken = stockTaken[v.variantId];
      if (taken != null && taken != 0 && !v.unlimitedStock) v = v.withStock(v.stock - taken); // negative = a return put units back
      (byProduct[r['productId'] as String] ??= []).add(v);
    }
    final out = <PosProductModel>[];
    for (final r in prods) {
      final j = jsonDecode(r['json'] as String) as Map<String, dynamic>;
      final vs = byProduct['${j['productId']}'];
      if (vs == null || vs.isEmpty) continue; // nothing to sell
      out.add(PosProductModel.fromJson({...j, 'variants': <dynamic>[]}).withVariants(vs));
    }
    return out;
  }

  /// A scanned code: the product that owns the variant with this barcode (or SKU), straight from the device.
  Future<PosProductModel?> findByCode(String storeId, String code, {Map<String, int> stockTaken = const {}}) async {
    final db = await _open();
    final r = await db.rawQuery('SELECT productId FROM variants WHERE storeId = ? AND (barcode = ? OR sku = ?) LIMIT 1', [storeId, code, code]);
    if (r.isEmpty) return null;
    final found = await loadByProductIds(storeId, ['${r.first['productId']}'], stockTaken: stockTaken);
    return found.isEmpty ? null : found.first;
  }

  Future<void> clear(String storeId) async {
    final db = await _open();
    await db.transaction((txn) async {
      await txn.delete('products', where: 'storeId = ?', whereArgs: [storeId]);
      await txn.delete('variants', where: 'storeId = ?', whereArgs: [storeId]);
      await txn.delete('meta', where: 'storeId = ?', whereArgs: [storeId]);
      await txn.delete('price_books', where: 'storeId = ?', whereArgs: [storeId]);
      await txn.delete('customer_books', where: 'storeId = ?', whereArgs: [storeId]);
    });
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
