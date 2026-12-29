import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_device_model.dart';
import 'package:solvexo_pos/app/network/api_constaints.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/app/network/base_client.dart';
import 'package:solvexo_pos/app/network/dio_exception_handler.dart';

/// Device registration endpoints. Register / list / revoke are owner-only on the backend; on a registered device the Dio
/// layer attaches the owner's short-lived in-memory session to them (see OwnerRoutes), never the device token.
class PosDeviceRepository {
  PosDeviceRepository({BaseClient? client}) : _client = client ?? BaseClient();
  final BaseClient _client;

  Future<PosDeviceRegistration?> register({required String storeId, required String registerId, required String name, String? platform}) async {
    try {
      final res = await _client.post(
        ApiConstants.posDevices,
        data: {'storeId': storeId, 'registerId': registerId, 'name': name, if (platform != null) 'platform': platform},
        requiresAuth: true,
      );
      final data = res.data is Map ? (res.data as Map)['data'] as Map<String, dynamic>? : null;
      if (data == null || data['deviceToken'] == null) return null;
      return PosDeviceRegistration(deviceId: data['deviceId'].toString(), deviceToken: data['deviceToken'] as String);
    } on DioException catch (e) {
      DioExceptionHandler.handleDioException(e);
      return null;
    } catch (e) {
      debugPrint('❌ registerDevice: $e');
      return null;
    }
  }

  Future<List<PosDeviceModel>?> list(String storeId) async {
    try {
      final res = await _client.get(ApiConstants.posDevicesOfStore(storeId), requiresAuth: true);
      final list = (res.data is Map ? (res.data as Map)['data'] : null) as List<dynamic>?;
      return list?.map((e) => PosDeviceModel.fromJson(e as Map<String, dynamic>)).toList();
    } on DioException catch (e) {
      DioExceptionHandler.handleDioException(e);
      return null;
    } catch (e) {
      debugPrint('❌ listDevices: $e');
      return null;
    }
  }

  Future<bool> revoke(String storeId, String deviceId) async {
    try {
      final res = await _client.post(ApiConstants.posDeviceRevoke(storeId, deviceId), data: const {}, requiresAuth: true);
      return res.data is Map && (res.data as Map)['success'] == true;
    } on DioException catch (e) {
      DioExceptionHandler.handleDioException(e);
      return false;
    } catch (e) {
      debugPrint('❌ revokeDevice: $e');
      return false;
    }
  }

  /// The device retiring itself (full sign-out): its token stops working server-side. Best effort — the owner can always
  /// revoke it from the Devices screen if this could not be reached.
  Future<void> signOutSelf() async {
    try {
      await _client.post(ApiConstants.posDeviceSignOut, data: const {}, requiresAuth: true);
    } catch (e) {
      debugPrint('⚠️ device sign-out (server) failed: $e');
    }
  }

  /// L3.2: this till's FCM token for "New online order" pushes (null / empty clears it). Best effort — a push problem never blocks anything.
  Future<bool> setPushToken(String? token) async {
    try {
      final r = await _client.post(ApiConstants.posDevicePushToken, data: {'token': token}, requiresAuth: true);
      debugPrint('✅ push token registered (HTTP ${r.statusCode})');
      return true;
    } catch (e) {
      debugPrint('⚠️ push token (server) failed: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>> _managerHeaders() async {
    final t = await AppPreferences.getPosEmployeeToken();
    return t == null ? {} : {'x-pos-employee-token': t};
  }

  /// Owner / manager: can the server send push, and has THIS till registered? (No key material comes back.) Null when it could not be read.
  Future<PushStatus?> pushStatus() async {
    try {
      final r = await _client.get(ApiConstants.posPushStatus, requiresAuth: true, headers: await _managerHeaders());
      final d = r.data is Map ? (r.data as Map)['data'] : null;
      final st = d is Map ? PushStatus.fromJson(Map<String, dynamic>.from(d)) : null;
      for (final e in st?.recent ?? const <PushLogEntry>[]) {
        debugPrint('📣 push log: $e'); // the server's last pushes (no tokens / customer data)
      }
      return st;
    } catch (e) {
      debugPrint('⚠️ push status: $e');
      return null;
    }
  }

  /// Owner / manager: a harmless test push to this till. `error` is a short reason when it was not sent.
  Future<({bool sent, String? error})> sendTestPush() async {
    try {
      final r = await _client.post(ApiConstants.posPushTest, data: const {}, requiresAuth: true, headers: await _managerHeaders());
      final d = r.data is Map ? (r.data as Map)['data'] : null;
      final sent = d is Map && d['sent'] == true;
      return (sent: sent, error: sent ? null : (d is Map ? d['code']?.toString() : null) ?? 'send_failed');
    } on DioException catch (e) {
      final body = e.response?.data;
      final code = body is Map ? (body['code'] ?? (body['message'] is Map ? (body['message'] as Map)['code'] : null)) : null;
      return (sent: false, error: code?.toString() ?? 'request_failed');
    } catch (_) {
      return (sent: false, error: 'request_failed');
    }
  }
}

/// What the server says about push. `ready` = credentials parsed and name a project. Never carries key contents.
class PushStatus {
  const PushStatus({required this.configured, required this.ready, this.projectId, this.problem, this.deviceRegistered = false, this.recent = const []});
  final bool configured;
  final bool ready;
  final String? projectId;
  final String? problem;
  final bool deviceRegistered;

  /// The server's last pushes (newest first): order number, tills targeted / accepted, FCM error codes. No tokens, no customer data.
  final List<PushLogEntry> recent;

  factory PushStatus.fromJson(Map<String, dynamic> j) => PushStatus(
    configured: j['configured'] == true,
    ready: j['ready'] == true,
    projectId: j['projectId']?.toString(),
    problem: j['problem']?.toString(),
    deviceRegistered: j['deviceRegistered'] == true,
    recent: [for (final e in (j['recentPushes'] as List? ?? const [])) if (e is Map) PushLogEntry.fromJson(Map<String, dynamic>.from(e))],
  );
}

class PushLogEntry {
  const PushLogEntry({required this.at, required this.type, this.orderNumber, required this.targeted, required this.accepted, this.errorCodes = const []});
  final String at;
  final String type;
  final String? orderNumber;
  final int targeted;
  final int accepted;
  final List<String> errorCodes;

  factory PushLogEntry.fromJson(Map<String, dynamic> j) => PushLogEntry(
    at: '${j['at']}',
    type: '${j['type']}',
    orderNumber: j['orderNumber']?.toString(),
    targeted: (j['targeted'] as num?)?.toInt() ?? 0,
    accepted: (j['accepted'] as num?)?.toInt() ?? 0,
    errorCodes: [for (final c in (j['errorCodes'] as List? ?? const [])) '$c'],
  );

  @override
  String toString() => '$at $type order=${orderNumber ?? '-'} targeted=$targeted accepted=$accepted errors=${errorCodes.isEmpty ? '-' : errorCodes.join(',')}';
}
