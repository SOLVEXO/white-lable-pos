import 'package:flutter/foundation.dart';
import 'package:solvexo_pos/utils/money.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/utils/pos_role.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';

class PosOrdersController extends GetxController {
  PosOrdersController({PosRepository? posRepository}) : _posRepo = posRepository ?? PosRepository();

  final PosRepository _posRepo;

  final ScrollController scrollController = ScrollController();

  final RxBool isLoading    = true.obs;
  final RxBool isLoadingMore = false.obs;
  final RxString dateFilter  = 'All time'.obs;
  final Rx<DateTime?> fromDate = Rx(null);
  final Rx<DateTime?> toDate   = Rx(null);

  final RxList<PosSaleModel> sales = <PosSaleModel>[].obs;
  final RxString paymentFilter = 'All'.obs;
  final RxString statusFilter  = 'All'.obs;
  final RxString processingId  = ''.obs;
  /// The receipt number typed in the search box (OFF-…, INV-…, sale number, CN-…). Non-empty = the list shows that lookup across the WHOLE store.
  final RxString searchQuery = ''.obs;
  final RxString currencySymbol = Money.symbol().obs;
  /// See PosRole.isCurrentEmployeeManager's doc comment — gates the
  /// quick refund/void actions to match the backend's actual (if weak) check.
  final RxBool isManager = false.obs;

  /// G5.1 (managers): orders of one cashier and / or one register — store-wide (not only this shift) while either is set
  final Rxn<({String id, String name})> cashierFilter = Rxn<({String id, String name})>();
  final Rxn<({String id, String name})> registerFilter = Rxn<({String id, String name})>();
  Future<List<({String id, String name})>> cashierOptions() async =>
      [for (final e in await _posRepo.getTeamMembers(_storeId) ?? const []) (id: e.id, name: e.name)]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  Future<List<({String id, String name})>> registerOptions() async => [for (final r in await _posRepo.listRegisters(_storeId)) (id: r.id, name: r.name)];
  void setCashierFilter(({String id, String name})? v) {
    cashierFilter.value = v;
    loadSales();
  }
  void setRegisterFilter(({String id, String name})? v) {
    registerFilter.value = v;
    loadSales();
  }
  bool get _storeWide => cashierFilter.value != null || registerFilter.value != null;

  /// The store / shift / currency are read once; a search typed before they are in must wait for them (an empty store id was a 500).
  late final Future<void> _ready = _loadContext();

  String _storeId   = '';
  String _sessionId = '';
  int _page = 1;
  /// more pages on the server (observable: the totals card and the "Load more" button follow it)
  final RxBool hasMoreRx = true.obs;

  static const statusFilters = ['All', 'completed', 'held', 'refunded', 'voided', 'partially_refunded'];

  // ── Computed stats ───────────────────────────────────────────────────────
  // Payment/status filters are now applied server-side (see loadSales/
  // loadMore), so `sales` already only contains matching rows. These totals
  // still only cover the pages loaded so far, not the full server-side
  // result set — there's no filtered-aggregate endpoint to total against —
  // so the UI labels them "(loaded)" rather than implying a full total.
  // Only real sales count (held / voided / fully refunded rows do not), net of partial refunds — the same rows the shift report counts.
  // A sale paid with exchange credit is a sale but never cash: its value was already counted as cash on the sale that was returned.
  Iterable<PosSaleModel> get _counted => sales.where((t) => t.status == 'completed' || t.status == 'partially_refunded');
  double get totalSales  => _counted.fold(0.0, (s, t) => s + t.total - t.refundedAmount);
  double get avgTransaction => _counted.isEmpty ? 0.0 : totalSales / _counted.length;
  double get cashTotal  => _counted.fold(0.0, (s, t) => s + (t.paymentMethod == 'cash' ? t.total - t.refundedAmount : 0.0));
  int    get txnCount   => _counted.length;
  bool   get hasMore    => hasMoreRx.value;

  /// The server's own count for the current filter (all pages), so "N of M" is honest while only some pages are loaded.
  final RxInt serverTotal = 0.obs;

  List<PosSaleModel> get filteredSales => sales;

  @override
  void onInit() {
    super.onInit();
    _ready.then((_) => loadSales());
    PosRole.isCurrentEmployeeManager().then((v) => isManager.value = v);
    scrollController.addListener(() {
      if (scrollController.position.pixels >= scrollController.position.maxScrollExtent - 200) {
        loadMore();
      }
    });
  }

  @override
  void onClose() {
    scrollController.dispose();
    super.onClose();
  }

  Future<void> _loadContext() async {
    _storeId   = await AppPreferences.getStoreId()      ?? '';
    _sessionId = await AppPreferences.getPosSessionId() ?? '';
    await _posRepo.getPosSettings(_storeId); // also configures Money (store currency + exponent)
    currencySymbol.value = Money.symbol(); // from the store's currency code, never free text
  }

  String? _fmtDate(DateTime? d) => d?.toIso8601String().split('T').first;
  String? get _paymentParam => paymentFilter.value == 'All' ? null : paymentFilter.value;
  String? get _statusParam => statusFilter.value == 'All' ? null : statusFilter.value;

  Future<void> searchByReceipt(String raw) async {
    await _ready;
    searchQuery.value = raw.trim();
    await loadSales();
  }

  /// One page of the Sales list. In debug builds every request and answer is logged (shift id, page, filters → count, total, first / last id),
  /// so a device run shows exactly what the list asked for and got. Nothing is logged in profile / release builds.
  Future<({List<PosSaleModel> items, bool hasMore, int total, int totalPages})> _fetchPage(int page) async {
    final session = _sessionId.isEmpty || _storeWide ? null : _sessionId;
    final filters = 'employee=${cashierFilter.value?.id} register=${registerFilter.value?.id} from=${_fmtDate(fromDate.value)} to=${_fmtDate(toDate.value)} pay=$_paymentParam status=$_statusParam storeWide=$_storeWide';
    if (kDebugMode) debugPrint('[sales-list] → page=$page session=$session store=$_storeId $filters');
    try {
      final r = await _posRepo.getSales(
        storeId: _storeId,
        sessionId: session,
        employeeId: cashierFilter.value?.id,
        registerId: registerFilter.value?.id,
        page: page,
        from: _fmtDate(fromDate.value),
        to: _fmtDate(toDate.value),
        paymentMethod: _paymentParam,
        status: _statusParam,
      );
      if (kDebugMode) debugPrint('[sales-list] ← page=$page count=${r.items.length} total=${r.total} totalPages=${r.totalPages} hasMore=${r.hasMore} first=${r.items.isEmpty ? '-' : r.items.first.id} last=${r.items.isEmpty ? '-' : r.items.last.id}');
      return r;
    } catch (e) {
      if (kDebugMode) debugPrint('[sales-list] ✗ page=$page $e');
      rethrow;
    }
  }

  Future<void> loadSales() async {
    isLoading.value = true;
    _page = 1;
    try {
      // The open shift can change after this controller was created (a shift opened or switched later, a fresh login): never page through a stale shift id.
      _sessionId = await AppPreferences.getPosSessionId() ?? '';
      if (searchQuery.value.isNotEmpty && _storeId.isNotEmpty) {
        // a receipt-number lookup is store-wide (the return may be at a different till than the sale), not limited to this shift
        sales.assignAll(await _posRepo.lookupSales(_storeId, searchQuery.value));
        hasMoreRx.value = false;
        return;
      }
      final result = await _fetchPage(1);
      sales.assignAll(result.items);
      hasMoreRx.value = result.hasMore;
      serverTotal.value = result.total;
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> loadMore() async {
    if (isLoadingMore.value || !hasMoreRx.value || isLoading.value) return;
    isLoadingMore.value = true;
    try {
      final result = await _fetchPage(_page + 1);
      sales.addAll(result.items);
      _page++;
      hasMoreRx.value = result.hasMore;
      serverTotal.value = result.total;
    } finally {
      isLoadingMore.value = false;
    }
  }

  Future<void> refreshData() => loadSales();

  // Filters are applied server-side, so changing either re-fetches page 1.
  void setPaymentFilter(String method) {
    paymentFilter.value = method;
    loadSales();
  }

  void setStatusFilter(String status) {
    statusFilter.value = status;
    loadSales();
  }

  void setDateRange(DateTime? from, DateTime? to) {
    fromDate.value = from;
    toDate.value = to;
    dateFilter.value = (from == null && to == null)
        ? 'All time'
        : '${_fmtDate(from) ?? '…'} → ${_fmtDate(to) ?? '…'}';
    loadSales();
  }

  void openSaleDetail(PosSaleModel sale) => Get.toNamed(Routes.posSaleDetail, arguments: sale.id);
}
