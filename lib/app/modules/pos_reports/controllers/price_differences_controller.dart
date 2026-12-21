import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_biz_report_models.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/modules/pos_reports/controllers/reports_common.dart';

/// L1: sales the till priced locally that the server would have priced differently (accepted at the sold price, never re-charged).
/// Online only; manager/owner. `alertOnly` shows just the ones above the store's threshold.
class PriceDifferencesController extends GetxController {
  PriceDifferencesController({PosRepository? repository, String? storeId}) : _repo = repository ?? PosRepository(), _storeIdOverride = storeId;
  final PosRepository _repo;
  final String? _storeIdOverride;

  final RxList<Map<String, dynamic>> sales = <Map<String, dynamic>>[].obs;
  final RxBool loading = true.obs;
  final RxBool loadingMore = false.obs;
  final RxBool alertOnly = false.obs;
  final RxnString error = RxnString();
  final RxInt total = 0.obs;
  int _page = 1;

  bool get hasMore => sales.length < total.value;

  @override
  void onInit() {
    super.onInit();
    load();
  }

  Future<void> setAlertOnly(bool v) async {
    alertOnly.value = v;
    await load();
  }

  Future<void> load() async {
    error.value = null;
    if (!reportsOnline()) {
      loading.value = false;
      return;
    }
    loading.value = true;
    final r = await _repo.getPriceDifferences(await reportsStoreId(_storeIdOverride), alertOnly: alertOnly.value);
    if (r == null) {
      error.value = reportErrorMessage(_repo.lastErrorCode, fallback: 'Could not load the price differences. Try again.');
    } else {
      sales.assignAll(r.sales);
      total.value = r.total;
      _page = 1;
    }
    loading.value = false;
  }

  Future<void> loadMore() async {
    if (!hasMore || loadingMore.value) return;
    loadingMore.value = true;
    final r = await _repo.getPriceDifferences(await reportsStoreId(_storeIdOverride), alertOnly: alertOnly.value, page: _page + 1);
    if (r != null) {
      sales.addAll(r.sales);
      _page++;
    }
    loadingMore.value = false;
  }
}
