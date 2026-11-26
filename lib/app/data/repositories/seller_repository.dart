import 'package:solvexo_pos/app/data/models/common_models/store_model.dart';
import 'package:solvexo_pos/app/network/api_constaints.dart';
import 'package:solvexo_pos/app/network/base_client.dart';
import 'package:solvexo_pos/app/network/dio_exception_handler.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

enum MyStoresFailure { network, forbidden, unauthorized, other }

class MyStoresResult {
  const MyStoresResult(this.stores, [this.failure]);
  final List<StoreModel> stores;
  final MyStoresFailure? failure;
}

class SellerRepository {
  final BaseClient _client = BaseClient();

  // ─── GET /api/store/my-stores ─────────────────────────────────────────────

  Future<List<StoreModel>> getMyStores() async => (await fetchMyStores()).stores;

  /// Same call, but says WHY the list is empty: no store on the account ([failure] null) versus a request that failed.
  /// No error toast here — the sign-in flow shows one clear message of its own.
  Future<MyStoresResult> fetchMyStores() async {
    try {
      debugPrint('📤 getMyStores → ${ApiConstants.myStores}');
      final response = await _client.get(
        ApiConstants.myStores,
        requiresAuth: true,
      );
      if (response.data['success'] == true) {
        final list = response.data['data'] as List<dynamic>;
        return MyStoresResult(
          list.map((e) => StoreModel.fromJson(e as Map<String, dynamic>)).toList(),
        );
      }
      return const MyStoresResult([], MyStoresFailure.other);
    } on DioException catch (e) {
      debugPrint('❌ getMyStores: ${e.type} ${e.response?.statusCode}');
      final status = e.response?.statusCode;
      if (status == 403) return const MyStoresResult([], MyStoresFailure.forbidden);
      if (status == 401) return const MyStoresResult([], MyStoresFailure.unauthorized);
      if (e.response == null) return const MyStoresResult([], MyStoresFailure.network);
      return const MyStoresResult([], MyStoresFailure.other);
    } catch (e) {
      debugPrint('❌ getMyStores error: $e');
      return const MyStoresResult([], MyStoresFailure.other);
    }
  }

  // ─── GET /api/store/getStoreById/:id ──────────────────────────────────────

  Future<StoreModel?> getStoreById(String id) async {
    try {
      final response = await _client.get(
        ApiConstants.getStoreById(id),
        requiresAuth: true,
      );
      if (response.data['success'] == true) {
        return StoreModel.fromJson(
          response.data['data'] as Map<String, dynamic>,
        );
      }
      return null;
    } on DioException catch (e) {
      DioExceptionHandler.handleDioException(e);
      return null;
    } catch (e) {
      debugPrint('❌ getStoreById error: $e');
      return null;
    }
  }
}
