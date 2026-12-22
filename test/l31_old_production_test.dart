// L3.1 / device check 2026-12-22: against the deployed (G5.1 + L1) backend every newer feature stays hidden and no call is made to a route that is
// not there; the pricing feed needs a PIN session; a refused whole batch falls back to one-by-one sends.
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/online_order_sync_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/network/base_client.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

class _MockClient extends Mock implements BaseClient {}

/// What production answers today: release #2 present (L1 deployed) but none of the L2 / L3 features.
const _prodFeatures = {'localFirstSales', 'salesBatch', 'pricingSync', 'deltaSync', 'priceDifferences', 'barcodeGenerate'};

Response _res(Object data, {int status = 200}) => Response(requestOptions: RequestOptions(path: '/x'), statusCode: status, data: data);

void main() {
  late _MockClient client;
  late PosRepository repo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    client = _MockClient();
    repo = PosRepository(client: client);
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features.assignAll(_prodFeatures);
  });
  tearDown(() {
    ServerCapabilities.releaseTwo.value = null;
    ServerCapabilities.features.clear();
  });

  void verifyNoCalls() {
    verifyNever(() => client.get(any(), queryParameters: any(named: 'queryParameters'), data: any(named: 'data'), requiresAuth: any(named: 'requiresAuth'), responseType: any(named: 'responseType'), validateStatus: any(named: 'validateStatus'), retryable: any(named: 'retryable'), headers: any(named: 'headers')));
    verifyNever(() => client.post(any(), data: any(named: 'data'), queryParameters: any(named: 'queryParameters'), requiresAuth: any(named: 'requiresAuth'), headers: any(named: 'headers')));
  }

  test('"old production" capabilities: exchanges, online orders and the other new features are not advertised', () {
    expect(ServerCapabilities.advertises('exchanges'), isFalse);
    expect(ServerCapabilities.advertises('onlineOrders'), isFalse);
    expect(ServerCapabilities.advertises('offlineApproval'), isFalse);
    expect(OnlineOrderSyncService.supported, isFalse);
    expect(ServerCapabilities.advertises('salesBatch'), isTrue);
    // nothing known yet: the strict check hides, it never guesses
    ServerCapabilities.releaseTwo.value = null;
    expect(ServerCapabilities.advertises('exchanges'), isFalse);
  });

  test('no call is made to offline-approvers, sales/returned, customers/sync or online-orders on that server', () async {
    expect(await repo.refreshOfflineApprovers('st1'), isFalse);
    expect(await repo.returnedSince('st1'), isNull);
    expect(await repo.customersDelta('st1'), isNull);
    expect(await repo.onlineOrdersDelta('st1'), isNull);
    verifyNoCalls();
  });

  test('the pricing feed is not asked for without a PIN session (it answered 403 POS_PIN_REQUIRED), and sends the token with one', () async {
    expect(await repo.getPricingDelta('st1'), isNull);
    verifyNoCalls();

    await AppPreferences.setPosEmployeeToken('tok');
    Map<String, dynamic>? sent;
    when(() => client.get(any(), queryParameters: any(named: 'queryParameters'), data: any(named: 'data'), requiresAuth: any(named: 'requiresAuth'), responseType: any(named: 'responseType'), validateStatus: any(named: 'validateStatus'), retryable: any(named: 'retryable'), headers: any(named: 'headers'))).thenAnswer((i) async {
      sent = i.namedArguments[#headers] as Map<String, dynamic>?;
      return _res({'success': true, 'data': {'serverTime': '2026-12-22T10:00:00.000Z', 'more': false, 'priceBooks': [], 'assignments': []}});
    });
    await repo.getPricingDelta('st1');
    expect(sent, {'x-pos-employee-token': 'tok'});
  });

  test('a whole batch refused with 400 (the deployed guard cannot find a storeId) is "unsupported" → the caller sends the sales one by one', () async {
    when(() => client.post(any(), data: any(named: 'data'), queryParameters: any(named: 'queryParameters'), requiresAuth: any(named: 'requiresAuth'), headers: any(named: 'headers'))).thenThrow(
      DioException(requestOptions: RequestOptions(path: '/pos/sales/batch'), type: DioExceptionType.badResponse, response: _res({'message': 'storeId is required', 'statusCode': 400}, status: 400)),
    );
    final r = await repo.submitRawSalesBatch([(key: 'a', payload: {'storeId': 'st1'}, employeeToken: null, provisional: null)]);
    expect(r.unsupported, isTrue);
    expect(r.connectivityError, isFalse);
  });
}
