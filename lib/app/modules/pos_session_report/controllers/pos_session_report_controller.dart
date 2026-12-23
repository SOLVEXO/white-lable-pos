import 'package:solvexo_pos/app/data/models/pos/pos_report_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

class PosSessionReportController extends GetxController {
  PosSessionReportController({PosRepository? posRepository}) : _posRepo = posRepository ?? PosRepository();

  final PosRepository _posRepo;

  final RxBool isLoading = true.obs;
  final Rx<PosSessionReportModel?> report = Rx(null);

  String sessionId = '';

  @override
  void onInit() {
    super.onInit();
    sessionId = Get.arguments is String ? Get.arguments as String : '';
    _load();
  }

  Future<void> _load() async {
    isLoading.value = true;
    try {
      // "Shift summary" on Home / More opens this screen with no argument: it means the shift that is open now.
      if (sessionId.isEmpty) sessionId = await AppPreferences.getPosSessionId() ?? '';
      if (sessionId.isEmpty) return;
      report.value = await _posRepo.getSessionReport(sessionId);
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> refreshData() => _load();
}
