// L2.2: the on-device sale ledger, offline returns and exchanges from it, the credit check (expectedCreditMinor), the offline limits, and the replay order.
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:responsive_sizer/responsive_sizer.dart';
import 'package:solvexo_pos/app/modules/pos_offline_return/views/offline_return_view.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:solvexo_pos/app/data/local/pending_sale_local_store.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/modules/pos_offline_return/controllers/offline_return_controller.dart';
import 'package:solvexo_pos/utils/money.dart';
import 'package:solvexo_pos/utils/offline_returns.dart';
import 'package:solvexo_pos/utils/sale_ledger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'l1_local_first_store_test.dart' show payload, receiptFor;

class _MockRepo extends Mock implements PosRepository {}

typedef _R = ({bool success, bool connectivityError, bool retryable, String? message, String? code});
const _R _ok = (success: true, connectivityError: false, retryable: false, message: null, code: null);
AesGcmQueueCipher _cipher() => AesGcmQueueCipher(fixedKey: SecretKey(List.filled(32, 5)));
DateTime _now = DateTime(2026, 12, 22, 12);
const _R _lost = (success: false, connectivityError: true, retryable: true, message: 'offline', code: null);

/// a repo that is unreachable (what the background sync kicked off by every enqueue sees until the test installs its own answers)
void stubOffline(Mock r0) {
  final r = r0 as _MockRepo;
  when(() => r.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => _lost);
  when(() => r.submitRawReturn(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => _lost);
  when(() => r.submitRawExchange(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => _lost);
}

/// lets the background sync of an enqueue finish
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 80));

const _rules = OfflineReturnRules(cashierReturnsEnabled: true, isManager: true);

/// Tea ×2 at 100.00 with 10 % tax → 220.00 paid in cash. Lines: [Tea].
LedgerSale _tea({String key = 'sale-1', List<LedgerTender>? tenders, DateTime? at, String number = 'R1-000001'}) => LedgerSale.fromCart(
      key: key,
      storeId: 'st1',
      createdAt: at ?? _now.subtract(const Duration(hours: 2)),
      exponent: 2,
      currency: 'USD',
      discountMinor: 0,
      taxMinor: 2000,
      totalMinor: 22000,
      tenders: tenders ?? const [LedgerTender('cash', 22000)],
      localNumber: number,
      items: const [(name: 'Tea', variantId: 'v1', productId: 'p1', qty: 2, unitMinor: 10000, grossMinor: 20000, taxable: true, isCustom: false)],
    );

void main() {
  late Directory tmp;
  late PendingSaleLocalStore store;
  late _MockRepo repo;
  late PendingSaleSyncService svc;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    Get.testMode = true;
    Money.configure(currency: 'USD', exponent: 2);
  });
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('l22_');
    store = PendingSaleLocalStore(dbPath: '${tmp.path}/q.db', cipher: _cipher());
    repo = _MockRepo();
    ServerCapabilities.releaseTwo.value = false;
    svc = PendingSaleSyncService(posRepository: repo, localStore: store, currentStoreId: () async => 'st1', currentDeviceId: () async => 'DEV', clock: () => _now, persistLastSync: false, hasCredentials: () => true);
    _now = DateTime(2026, 12, 22, 12);
    stubOffline(repo);
  });
  tearDown(() async {
    svc.onClose();
    await store.close();
    await tmp.delete(recursive: true);
    ServerCapabilities.releaseTwo.value = null;
  });

  Future<void> record(LedgerSale s) => store.enqueueLocalSale(s.key, payload(s.key), deviceShort: 'DEV', buildReceipt: receiptFor, ledger: s, registerPrefix: 'R1');

  group('ledger maths = the server\'s (numbers produced by pos-documents.util.ts)', () {
    test('discount / tax shares and unit-by-unit return credits agree to the minor unit', () {
      List<List<int>> credits(List<({int gross, bool taxable})> lines, int disc, int tax, List<int> sold) {
        final bd = lineBreakdown(lines, disc, tax);
        return [
          for (var i = 0; i < lines.length; i++)
            [for (var k = 0; k < sold[i]; k++) returnLineAmounts(bd[i], sold[i], k, 1).total]
        ];
      }

      expect(credits([(gross: 1000, taxable: true), (gross: 333, taxable: true), (gross: 667, taxable: false)], 150, 87, [2, 3, 1]), [[495, 495], [110, 110, 110], [617]]);
      expect(credits([(gross: 999, taxable: true), (gross: 1, taxable: true)], 7, 101, [3, 1]), [[365, 363, 365], [1]]);
      expect(credits([(gross: 2500, taxable: true), (gross: 1250, taxable: true), (gross: 10, taxable: true)], 333, 250, [5, 5, 2]), [[489, 489, 489, 489, 489], [245, 244, 244, 244, 245], [5, 5]]);
      final bd = lineBreakdown([(gross: 1000, taxable: true), (gross: 333, taxable: true), (gross: 667, taxable: false)], 150, 87);
      expect(bd.map((b) => [b.discount, b.tax]), [[75, 65], [25, 22], [50, 0]]);
    });
  });

  group('ledger store', () {
    test('written with the sale in one transaction; found by local number, OFF- form, key, server number and invoice; sealed at rest', () async {
      await record(_tea());
      expect((await store.ledgerFind('st1', 'R1-000001')).single.key, 'sale-1');
      expect((await store.ledgerFind('st1', 'r1-000001')).single.key, 'sale-1');
      expect((await store.ledgerFind('st1', 'OFF-R1-000001')).single.key, 'sale-1');
      expect((await store.ledgerFind('st1', 'sale-1')).single.key, 'sale-1');
      expect(await store.ledgerFind('st1', 'R1-999999'), isEmpty);
      expect(await store.ledgerFind('other', 'R1-000001'), isEmpty);
      await store.noteSynced('sale-1', realNumber: 'POS-00042', saleId: 'srv-1');
      final e = (await store.ledgerFind('st1', 'POS-00042')).single;
      expect([e.localNumber, e.serverNumber, e.serverSaleId], ['R1-000001', 'POS-00042', 'srv-1']);
      await store.close();
      final raw = String.fromCharCodes(await File('${tmp.path}/q.db').readAsBytes());
      expect(raw.contains('Tea'), isFalse, reason: 'line names are encrypted');
      expect(raw.contains('"cash"'), isFalse, reason: 'tenders are encrypted');
    });

    test('pruned to the return window and a size cap; a sale still waiting in the queue is never pruned', () async {
      for (var i = 0; i < 6; i++) {
        await store.ledgerPut(_tea(key: 'k$i', number: 'R1-00000$i', at: _now.subtract(Duration(days: i * 10))));
      }
      expect(await store.ledgerCount('st1'), 6);
      // k0 (0d) k1 (10d) k2 (20d) k3 (30d) k4 (40d) k5 (50d); keep 30 days → k3.. are older-or-equal; cutoff is "older than 30 days"
      await store.ledgerPrune('st1', now: _now);
      final left = [for (final k in ['k0', 'k1', 'k2', 'k3', 'k4', 'k5']) if (await store.ledgerByKey(k) != null) k];
      expect(left, ['k0', 'k1', 'k2']);
      // the size cap: keep the newest 2
      await store.ledgerPrune('st1', now: _now, maxRows: 2);
      expect(await store.ledgerCount('st1'), 2);
      expect(await store.ledgerByKey('k0'), isNotNull);
      // an old sale that is still queued survives
      await store.enqueueLocalSale('old', payload('old'), deviceShort: 'DEV', buildReceipt: receiptFor, ledger: _tea(key: 'old', number: 'R1-000099', at: _now.subtract(const Duration(days: 90))));
      await store.ledgerPrune('st1', now: _now, maxRows: 100);
      expect(await store.ledgerByKey('old'), isNotNull);
      await store.remove('old');
      await store.ledgerPrune('st1', now: _now);
      expect(await store.ledgerByKey('old'), isNull);
    });

    test('what the server says was returned (any till) is merged in; the larger number wins', () async {
      await record(_tea());
      await store.ledgerApplyServerReturned('sale-1', {0: 1});
      expect((await store.ledgerByKey('sale-1'))!.returnable(0), 1);
      await store.ledgerApplyServerReturned('sale-1', {0: 0});
      expect((await store.ledgerByKey('sale-1'))!.returnable(0), 1);
    });
  });

  group('rules offline', () {
    test('a cash sale: credit from the ledger (Tea 1 of 2 = 110.00); returns already made on this till reduce what is left', () {
      final s = _tea();
      final p = OfflineReturnPlanner.plan(s, {0: 1}, rules: _rules, now: _now);
      expect(p.creditMinor, 11000);
      s.recordReturn(LedgerReturn(key: 'r1', at: _now, lines: {0: 1}, creditMinor: 11000));
      expect(() => OfflineReturnPlanner.plan(s, {0: 2}, rules: _rules, now: _now), throwsA(isA<LedgerRefusal>().having((e) => e.code, 'code', 'RETURN_TOO_MANY')));
      expect(OfflineReturnPlanner.plan(s, {0: 1}, rules: _rules, now: _now).creditMinor, 11000);
      s.recordReturn(LedgerReturn(key: 'r2', at: _now, lines: {0: 1}, creditMinor: 11000));
      expect(() => OfflineReturnPlanner.plan(s, {0: 1}, rules: _rules, now: _now), throwsA(isA<LedgerRefusal>().having((e) => e.code, 'code', 'RETURN_ALREADY_DONE')));
    });

    test('online-only legs fail fast with a plain message: card / bank refunds, store credit, QR, a sale older than the ledger', () {
      String code(void Function() f) {
        try {
          f();
          return 'ok';
        } on LedgerRefusal catch (e) {
          expect(e.message, isNotEmpty);
          return e.code;
        }
      }

      final card = _tea(tenders: const [LedgerTender('card', 22000, approvalCode: 'AP1')]);
      expect(code(() => OfflineReturnPlanner.plan(card, {0: 1}, rules: _rules, now: _now)), 'NEEDS_INTERNET');
      expect(code(() => OfflineReturnPlanner.plan(_tea(tenders: const [LedgerTender('cash', 11000), LedgerTender('other', 11000)]), {0: 1}, rules: _rules, now: _now)), 'NEEDS_INTERNET');
      expect(code(() => OfflineReturnPlanner.plan(_tea(tenders: const [LedgerTender('store_credit', 22000)]), {0: 1}, rules: _rules, now: _now)), 'NEEDS_INTERNET');
      expect(code(() => OfflineReturnPlanner.plan(_tea(tenders: const [LedgerTender('raast_qr', 22000)]), {0: 1}, rules: _rules, now: _now, exchangeNewTotalMinor: 30000)), 'NEEDS_INTERNET');
      expect(code(() => OfflineReturnPlanner.plan(_tea(at: _now.subtract(const Duration(days: 31))), {0: 1}, rules: _rules, now: _now)), 'LEDGER_TOO_OLD');
      // exchange where the customer PAYS the difference works even for a card original (the credit is applied, no card money moves)…
      expect(code(() => OfflineReturnPlanner.plan(card, {0: 1}, rules: _rules, now: _now, exchangeNewTotalMinor: 30000)), 'ok');
      // …but paying the difference BACK to a card needs the internet
      expect(code(() => OfflineReturnPlanner.plan(card, {0: 1}, rules: _rules, now: _now, exchangeNewTotalMinor: 5000)), 'NEEDS_INTERNET');
    });

    test('cashier returns off / over the limit / too many days / no receipt → a manager must be signed in (no PIN can be checked offline)', () {
      const cashier = OfflineReturnRules(cashierReturnsEnabled: true, returnApprovalAboveMinor: 5000, returnApprovalAfterDays: 0, isManager: false);
      try {
        OfflineReturnPlanner.plan(_tea(at: _now.subtract(const Duration(days: 2))), {0: 1}, rules: cashier, now: _now, receiptPresented: false);
        fail('should need a manager');
      } on LedgerRefusal catch (e) {
        expect(e.code, 'RETURN_NEEDS_MANAGER');
        expect(e.message, allOf(contains('above the return limit'), contains('too long since the sale'), contains('no receipt shown')));
      }
      expect(() => OfflineReturnPlanner.plan(_tea(), {0: 1}, rules: const OfflineReturnRules(cashierReturnsEnabled: false, isManager: false), now: _now), throwsA(isA<LedgerRefusal>()));
      final asManager = OfflineReturnPlanner.plan(_tea(), {0: 1}, rules: const OfflineReturnRules(cashierReturnsEnabled: false, isManager: true), now: _now);
      expect(asManager.needs, ['store_requires_manager']);
    });
  });

  group('end to end: sale → offline return / exchange → sync in order', () {
    OfflineReturnContext ctx() => const OfflineReturnContext(storeId: 'st1', sessionId: 'ses1', registerId: 'reg1', employeeId: 'emp1', employeeToken: 'tok', cashier: 'Sam', registerName: 'Till 1');

    OfflineReturnController controller({bool exchange = false, OfflineReturnRules rules = _rules}) => OfflineReturnController(
          exchange: exchange,
          sync: svc,
          context: () async => ctx(),
          rules: (_) async => rules,
          clock: () => _now,
          catalog: (_) async => const [
            PosProductModel(productId: 'p9', name: 'Coffee', type: 'physical', categoryId: 'c', variants: [PosProductVariant(variantId: 'v9', sku: 'COF', price: 200.0, stock: 5, isDefault: true)]),
          ],
        );

    test('RETURN: found by its receipt number with no network, credit from the ledger, queued behind the original, replayed in order with expectedCreditMinor', () async {
      await record(_tea());
      final c = controller();
      await c.find('R1-000001');
      expect(c.sale.value?.key, 'sale-1');
      c.setQty(0, 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(c.creditMinor, 11000);
      expect(await c.confirm(), isTrue);
      await settle();
      expect(c.receipt.value!.banner, 'RETURN');
      // the ledger already knows 1 of 2 came back; the rest can still be returned, not more
      expect((await store.ledgerByKey('sale-1'))!.returnable(0), 1);

      final order = <String>[];
      Map<String, dynamic>? body;
      when(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((i) async {
        order.add('sale');
        return _ok;
      });
      when(() => repo.submitRawReturn(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((i) async {
        order.add('return');
        final r = ((i.positionalArguments[0] as Map)['return'] as Map).cast<String, dynamic>();
        expect(r['originalKey'], 'sale-1');
        body = (r['body'] as Map).cast<String, dynamic>();
        return _ok;
      });
      await svc.syncNow(ignoreBackoff: true);
      expect(order, ['sale', 'return']);
      expect(body!['items'], [{'lineIndex': 0, 'qty': 1}]);
      expect(body!['expectedCreditMinor'], 11000);
      expect(body!['offline'], true);
      expect(await store.countPending(), 0);
      // the queued return carried the cashier's PIN session for the server to judge as of that moment
      verify(() => repo.submitRawReturn(any(), employeeToken: 'tok')).called(1);
    });

    test('a return of the same line beyond what is left is refused on the till (nothing queued)', () async {
      await record(_tea());
      final c = controller();
      await c.find('R1-000001');
      c.setQty(0, 2);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(await c.confirm(), isTrue);
      final again = controller();
      await again.find('R1-000001');
      expect(again.sale.value!.fullyReturned, isTrue);
      again.setQty(0, 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(again.plan.value, isNull);
      expect(await again.confirm(), isFalse);
      expect(again.error.value, contains('already been returned'));
      expect(await store.countPending(), 2); // the sale and ONE return
    });

    test('EXCHANGE (customer pays cash): credit 110.00 against Coffee 220.00 → net 110.00 cash; one queue row after the sale; new sale is in the ledger too', () async {
      await record(_tea());
      final c = controller(exchange: true);
      await c.find('R1-000001');
      c.setQty(0, 1);
      await c.search('cof');
      c.addVariant(c.results.single, c.results.single.variants.single);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(c.newTotalMinor, 20000); // tax rate is 0 in this fixture (no cached settings)
      expect(c.netMinor, 20000 - 11000);
      expect(await c.confirm(), isTrue);
      await settle();
      expect(c.receipt.value!.banner, 'EXCHANGE');
      final rows = await store.attentionRows();
      final ex = rows.firstWhere((r) => r.payload['exchange'] is Map);
      expect(ex.payload['exchange']['originalKey'], 'sale-1');
      expect((ex.payload['exchange']['return'] as Map)['expectedCreditMinor'], 11000);
      expect((ex.payload['payments'] as List).single, {'method': 'cash', 'amount': 90.0});
      expect(ex.payload['offline'], true);
      final newLedger = await store.ledgerByKey(ex.id);
      expect(newLedger!.tenders.map((t) => [t.method, t.amountMinor]), [['exchange_credit', 11000], ['cash', 9000]]);

      final order = <String>[];
      when(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async {
        order.add('sale');
        return _ok;
      });
      when(() => repo.submitRawExchange(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async {
        order.add('exchange');
        return _ok;
      });
      await svc.syncNow(ignoreBackoff: true);
      expect(order, ['sale', 'exchange']);
    });

    test('HOME-CART exchange mode: the cart\'s items arrive as the new items (priced locally); saving the exchange clears the cart', () async {
      await record(_tea());
      var cleared = false;
      const coffee = PosProductVariant(variantId: 'v9', sku: 'COF', price: 200.0, stock: 5, isDefault: true);
      const product = PosProductModel(productId: 'p9', name: 'Coffee', type: 'physical', categoryId: 'c', variants: [coffee]);
      final c = OfflineReturnController(
        exchange: true,
        sync: svc,
        context: () async => ctx(),
        rules: (_) async => _rules,
        clock: () => _now,
        seed: ExchangeSeed(const [(product: product, variant: coffee, qty: 2)], onSaved: () => cleared = true),
      )..onInit();
      expect(c.newLines.single.qty.value, 2);
      await c.find('R1-000001');
      c.setQty(0, 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(c.newTotalMinor, 40000);
      expect(c.netMinor, 40000 - 11000);
      expect(cleared, isFalse);
      expect(await c.confirm(), isTrue);
      expect(cleared, isTrue);
      await settle();
    });

    test('EXCHANGE: card as the way to pay the difference → fails fast with a clear message, nothing queued', () async {
      await record(_tea());
      final c = controller(exchange: true);
      await c.find('R1-000001');
      c.setQty(0, 1);
      await c.search('cof');
      c.addVariant(c.results.single, c.results.single.variants.single);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      c.setPayMethod('card');
      expect(c.problem.value, contains('need the internet'));
      expect(c.canConfirm, isFalse);
      expect(await store.countPending(), 1);
    });

    test('RETURN of a card sale: the screen says it needs the internet and offers no confirm', () async {
      await record(_tea(tenders: const [LedgerTender('card', 22000, approvalCode: 'AP1')]));
      final c = controller();
      await c.find('R1-000001');
      c.setQty(0, 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(c.problem.value, contains('needs the internet'));
      expect(c.canConfirm, isFalse);
    });

    test('a sale that is not in this till\'s ledger (older, or another till) says so plainly; a credit-note number needs the internet', () async {
      final c = controller();
      await c.find('R9-000777');
      expect(c.findMessage.value, OfflineReturnController.notHereMessage);
      await c.find('CN-000012');
      expect(c.findMessage.value, contains('internet'));
    });

    test('CREDIT MISMATCH: the server works out a different credit → the row is parked in Needs attention with a plain reason; nothing is retried or paid again', () async {
      await record(_tea());
      final c = controller();
      await c.find('R1-000001');
      c.setQty(0, 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await c.confirm();
      await settle();
      when(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => _ok);
      when(() => repo.submitRawReturn(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => (
            success: false, connectivityError: false, retryable: false, code: 'CREDIT_MISMATCH', message: OfflineReturnPlanner.syncMessage('CREDIT_MISMATCH', 'x')));
      await svc.syncNow(ignoreBackoff: true);
      expect(await store.countFailed(), 1);
      final row = (await store.attentionRows()).single;
      expect(row.errorCode, 'CREDIT_MISMATCH');
      expect(row.errorMessage, contains('a manager must check'));
      await svc.syncNow(ignoreBackoff: true);
      verify(() => repo.submitRawReturn(any(), employeeToken: any(named: 'employeeToken'))).called(1);
    });

    test('OVER-RETURN across two tills: each till thinks the whole line is still there; the server takes the first and refuses the second → the second is parked, never paid twice', () async {
      // two devices, same sale in both ledgers
      final dirB = await Directory.systemTemp.createTemp('l22b_');
      final storeB = PendingSaleLocalStore(dbPath: '${dirB.path}/q.db', cipher: _cipher());
      final repoB = _MockRepo();
      stubOffline(repoB);
      final svcB = PendingSaleSyncService(posRepository: repoB, localStore: storeB, currentStoreId: () async => 'st1', currentDeviceId: () async => 'DEVB', clock: () => _now, persistLastSync: false, hasCredentials: () => true);
      addTearDown(() async {
        svcB.onClose();
        await storeB.close();
        await dirB.delete(recursive: true);
      });
      await store.ledgerPut(_tea());
      await storeB.ledgerPut(_tea());
      final a = controller();
      final b = OfflineReturnController(sync: svcB, context: () async => ctx(), rules: (_) async => _rules, clock: () => _now);
      for (final c in [a, b]) {
        await c.find('R1-000001');
        c.setQty(0, 2);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(await c.confirm(), isTrue);
      }
      await settle();
      // till A syncs first: the server accepts; till B then asks for the same two units → a definite refusal
      when(() => repo.submitRawReturn(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => _ok);
      when(() => repoB.submitRawReturn(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => (
            success: false, connectivityError: false, retryable: false, code: null, message: 'Cannot refund 2 of "Tea" — only 0 unreturned'));
      await svc.syncNow(ignoreBackoff: true);
      await svcB.syncNow(ignoreBackoff: true);
      expect(await store.countPending(), 0);
      expect(await storeB.countFailed(), 1);
      expect((await storeB.attentionRows()).single.errorMessage, contains('Cannot refund'));
    });

    test('the original has not synced yet: the return WAITS (pending with a backoff), then goes', () async {
      await record(_tea());
      final c = controller();
      await c.find('R1-000001');
      c.setQty(0, 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await c.confirm();
      await settle();
      when(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => (success: false, connectivityError: true, retryable: true, message: 'offline', code: null));
      await svc.syncNow(ignoreBackoff: true);
      expect(await store.countPending(), 2);
      var tries = 0;
      when(() => repo.submitRawSale(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => _ok);
      when(() => repo.submitRawReturn(any(), employeeToken: any(named: 'employeeToken'))).thenAnswer((_) async => ++tries == 1
          ? (success: false, connectivityError: false, retryable: true, message: 'wait', code: 'ORIGINAL_NOT_SYNCED')
          : _ok);
      _now = _now.add(const Duration(hours: 1));
      await svc.syncNow(ignoreBackoff: true);
      expect(await store.countFailed(), 0);
      _now = _now.add(const Duration(hours: 1));
      await svc.syncNow(ignoreBackoff: true);
      expect(await store.countPending(), 0);
      expect(tries, 2);
    });
  });

  group('screen', () {
    testWidgets('find → lines → credit → confirm → "Return saved"; and a card sale shows the needs-internet message instead of a confirm', (t) async {
      late OfflineReturnController c;
      await t.runAsync(() async {
        await record(_tea());
        await record(_tea(key: 'card-1', number: 'R1-000002', tenders: const [LedgerTender('card', 22000, approvalCode: 'A1')]));
        c = OfflineReturnController(sync: svc, context: () async => const OfflineReturnContext(storeId: 'st1', sessionId: 'ses1', registerId: 'reg1', employeeId: 'emp1'), rules: (_) async => _rules, clock: () => _now);
        await c.find('R1-000001');
        c.setQty(0, 1);
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await t.binding.setSurfaceSize(const Size(800, 3000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(theme: AppTheme.light, home: OfflineReturnView(controller: c))));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      expect(find.byKey(const Key('orSaleRef')), findsOneWidget);
      expect(find.byKey(const Key('orRefund')), findsOneWidget);
      expect(find.textContaining('110.00'), findsWidgets);
      expect(t.widget<AppButton>(find.byKey(const Key('orConfirm'))).onPressed, isNotNull);
      await t.runAsync(() async {
        expect(await c.confirm(), isTrue);
      });
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      expect(find.byKey(const Key('orDone')), findsOneWidget);
      await t.runAsync(settle);
      // the card sale
      late OfflineReturnController d;
      await t.runAsync(() async {
        d = OfflineReturnController(sync: svc, context: () async => const OfflineReturnContext(storeId: 'st1', sessionId: 'ses1', registerId: 'reg1', employeeId: 'emp1'), rules: (_) async => _rules, clock: () => _now);
        await d.find('R1-000002');
        d.setQty(0, 1);
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await t.pumpWidget(ResponsiveSizer(builder: (_, __, ___) => GetMaterialApp(theme: AppTheme.light, home: OfflineReturnView(controller: d))));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      expect(find.byKey(const Key('orProblem')), findsOneWidget);
      expect(t.widget<AppButton>(find.byKey(const Key('orConfirm'))).onPressed, isNull);
      await t.pump(const Duration(seconds: 5));
    });
  });
}
