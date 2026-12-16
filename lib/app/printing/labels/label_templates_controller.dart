import 'package:get/get.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/labels/label_template_store.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// The label template editor: pick / add / duplicate / delete, change the size, barcode type and what is printed, set the default. Saved on
/// the device and (when the server has it) for every till of the store.
class LabelTemplatesController extends GetxController {
  LabelTemplatesController({LabelTemplateStore? store, String? storeId}) : _store = store ?? LabelTemplateStore(), _storeIdOverride = storeId;
  final LabelTemplateStore _store;
  final String? _storeIdOverride;

  final RxList<LabelTemplate> templates = <LabelTemplate>[].obs;
  final RxInt selected = 0.obs;
  final RxBool saving = false.obs;
  final RxBool dirty = false.obs;
  final RxnString error = RxnString();
  final RxnString notice = RxnString();

  LabelTemplate get current => templates[selected.value.clamp(0, templates.length - 1)];

  Future<String> _sid() async => _storeIdOverride ?? (await AppPreferences.getStoreId()) ?? '';

  @override
  void onInit() {
    super.onInit();
    load();
  }

  Future<void> load() async {
    templates.assignAll(await _store.refresh(await _sid()));
    selected.value = templates.indexWhere((t) => t.isDefault).clamp(0, templates.length - 1);
    dirty.value = false;
  }

  void select(int i) => selected.value = i.clamp(0, templates.length - 1);

  void _update(LabelTemplate t) {
    templates[selected.value] = t;
    dirty.value = true;
    notice.value = null;
  }

  void rename(String v) => _update(current.copyWith(name: v));
  void setSize(double w, double h) => _update(current.copyWith(widthMm: w, heightMm: h));
  void setBarcode(LabelBarcodeType t) => _update(current.copyWith(barcodeType: t));
  void setShow({bool? store, bool? variant, bool? price, bool? sku, bool? expiry, bool? lot}) =>
      _update(current.copyWith(showStoreName: store, showVariant: variant, showPrice: price, showSku: sku, showExpiry: expiry, showLot: lot));

  void makeDefault() {
    for (var i = 0; i < templates.length; i++) {
      templates[i] = templates[i].copyWith(isDefault: i == selected.value);
    }
    dirty.value = true;
  }

  void add() {
    final id = 't${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    templates.add(LabelTemplate(id: id, name: 'New template', isDefault: false));
    selected.value = templates.length - 1;
    dirty.value = true;
  }

  void duplicate() {
    final c = current;
    templates.add(c.copyWith(id: 't${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}', name: '${c.name} copy', isDefault: false));
    selected.value = templates.length - 1;
    dirty.value = true;
  }

  /// The last template cannot be deleted (a store always has one to print with).
  bool delete() {
    if (templates.length <= 1) {
      error.value = 'Keep at least one template.';
      return false;
    }
    final wasDefault = current.isDefault;
    templates.removeAt(selected.value);
    selected.value = 0;
    if (wasDefault) templates[0] = templates[0].copyWith(isDefault: true);
    dirty.value = true;
    return true;
  }

  String? get problem {
    for (var i = 0; i < templates.length; i++) {
      final p = templates[i].problem;
      if (p != null) return templates.length > 1 ? '${templates[i].name.isEmpty ? 'Template ${i + 1}' : templates[i].name}: $p' : p;
    }
    return null;
  }

  Future<bool> save() async {
    if (saving.value) return false;
    error.value = null;
    notice.value = null;
    final p = problem;
    if (p != null) {
      error.value = p;
      return false;
    }
    saving.value = true;
    try {
      final r = await _store.save(await _sid(), templates.toList());
      templates.assignAll(r.templates);
      dirty.value = false;
      if (r.error != null) {
        notice.value = r.error;
      } else {
        notice.value = 'Saved for every till of this store.';
      }
      return true;
    } finally {
      saving.value = false;
    }
  }
}
