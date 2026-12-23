import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/promotions/gift_card_tender.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';

typedef GcR = ({bool success, bool connectivityError, bool retryable, String? code, String? message, Map<String, dynamic>? data});

class _FakeRepo implements PosRepository {
  _FakeRepo(this.answer);
  final Future<GcR> Function() answer;
  int calls = 0;
  @override
  Future<GcR> giftCardRedeem(String storeId, {required String code, required double amount, required String saleRef}) {
    calls++;
    return answer();
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

GcR ok(double bal) => (success: true, connectivityError: false, retryable: false, code: null, message: null, data: {'balance': bal});
GcR fail(String code, {bool net = false}) => (success: false, connectivityError: net, retryable: net, code: code, message: 'm', data: null);

void main() {
  setUp(() {
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features..clear()..add('giftCards');
  });

  test('pays and reports the new balance', () async {
    final t = GiftCardTender(_FakeRepo(() async => ok(700)));
    final r = await t.pay('s', code: 'GC1', amount: 300, saleRef: 'a');
    expect(r.ok, true);
    expect(r.balanceAfter, 700);
  });

  test('offline fast-fails without calling the server', () async {
    final repo = _FakeRepo(() async => ok(1));
    final r = await GiftCardTender(repo, isOnline: () => false).pay('s', code: 'GC1', amount: 1, saleRef: 'a');
    expect(r.failure, GiftCardFailure.offline);
    expect(repo.calls, 0);
  });

  test('unsupported server, connectivity error and card problems map to clear failures', () async {
    ServerCapabilities.features.clear();
    expect((await GiftCardTender(_FakeRepo(() async => ok(1))).pay('s', code: 'x', amount: 1, saleRef: 'a')).failure, GiftCardFailure.unsupported);
    ServerCapabilities.features.add('giftCards');
    expect((await GiftCardTender(_FakeRepo(() async => fail('', net: true))).pay('s', code: 'x', amount: 1, saleRef: 'a')).failure, GiftCardFailure.offline);
    expect((await GiftCardTender(_FakeRepo(() async => fail('GIFT_CARD_INSUFFICIENT'))).pay('s', code: 'x', amount: 1, saleRef: 'a')).failure, GiftCardFailure.insufficient);
    expect((await GiftCardTender(_FakeRepo(() async => fail('GIFT_CARD_NOT_FOUND'))).pay('s', code: 'x', amount: 1, saleRef: 'a')).failure, GiftCardFailure.notFound);
  });
}
