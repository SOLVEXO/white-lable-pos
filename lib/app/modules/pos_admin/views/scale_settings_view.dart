import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/scale/scale_barcode.dart';
import 'package:solvexo_pos/app/data/scale/scale_rules_cache.dart';
import 'package:solvexo_pos/app/modules/pos/views/pos_hub_widgets.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// L7 — Settings → Weighing scale: the label rules (prefix, price or weight, digits, weight step), a test box that reads a scanned label with
/// them, and the report of existing product barcodes that start with a scale prefix.
class ScaleSettingsView extends StatefulWidget {
  const ScaleSettingsView({super.key, this.repository, this.cache});
  final PosRepository? repository;
  final ScaleRulesCache? cache;

  @override
  State<ScaleSettingsView> createState() => _ScaleSettingsViewState();
}

class _Row {
  _Row(ScaleRule r)
      : prefix = TextEditingController(text: r.prefix),
        item = TextEditingController(text: '${r.itemDigits}'),
        value = TextEditingController(text: '${r.valueDigits}'),
        unit = TextEditingController(text: '${r.weightUnitGrams}'),
        decimals = TextEditingController(text: '${r.priceDecimals}'),
        mode = r.mode,
        inner = r.innerCheck;
  final TextEditingController prefix, item, value, unit, decimals;
  ScaleMode mode;
  bool inner;
  void dispose() {
    for (final c in [prefix, item, value, unit, decimals]) {
      c.dispose();
    }
  }

  Map<String, dynamic> toJson() => {
        'prefix': prefix.text.trim(),
        'mode': mode == ScaleMode.price ? 'price' : 'weight',
        'itemDigits': int.tryParse(item.text.trim()) ?? 5,
        'valueDigits': int.tryParse(value.text.trim()) ?? 5,
        'innerCheck': inner,
        'weightUnitGrams': int.tryParse(unit.text.trim()) ?? 1,
        'priceDecimals': int.tryParse(decimals.text.trim()) ?? 2,
      };
}

class _ScaleSettingsViewState extends State<ScaleSettingsView> {
  late final PosRepository _repo = widget.repository ?? PosRepository();
  late final ScaleRulesCache _cache = widget.cache ?? ScaleRulesCache.shared;
  final _rows = <_Row>[];
  final _test = TextEditingController();
  String? _testResult;
  bool _saving = false, _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await _cache.loadLocal();
    final ok = await _cache.refresh();
    if (!mounted) return;
    for (final r in _rows) {
      r.dispose();
    }
    _rows..clear()..addAll([for (final r in _cache.rules) _Row(r)]);
    setState(() => _loading = false);
    if (!ok) CustomAppSnackbar.warning('Could not reach the server. Showing the rules saved on this device.'.tr);
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    _test.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final sid = await AppPreferences.getStoreId() ?? '';
    final res = await _repo.putScale(sid, [for (final r in _rows) r.toJson()]);
    if (!mounted) return;
    setState(() => _saving = false);
    if (res.success) {
      await _cache.refresh();
      CustomAppSnackbar.success('Saved.'.tr);
    } else {
      CustomAppSnackbar.error(res.message ?? 'Could not save the change.'.tr);
    }
  }

  void _runTest() {
    final parser = ScaleBarcodeParser(rules: [for (final r in _rows) ScaleRule.fromJson(r.toJson())]);
    final s = parser.parse(_test.text);
    setState(() => _testResult = s == null
        ? 'Not a scale label (or the check digit is wrong).'.tr
        : s.grams != null
            ? 'Weight label: item @a0, @a1 g'.trParams({'a0': s.itemCode, 'a1': '${s.grams}'})
            : 'Price label: item @a0, price @a1'.trParams({'a0': s.itemCode, 'a1': '${s.priceMinor}'}));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return HubScaffold(
      title: 'Weighing scale'.tr,
      listKey: const Key('scaleList'),
      children: [
        if (_loading) const Padding(padding: EdgeInsets.all(Space.s4), child: Center(child: CircularProgressIndicator())),
        HubSection('Label rules'.tr, [
          Padding(
            padding: const EdgeInsets.all(Space.s3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('A scale prints a label whose first digits say what it holds. Prefixes 21, 22 and 23 are kept for scales; the till never makes in-store barcodes with them.'.tr, style: t.body.copyWith(color: p.textSecondary)),
                for (var i = 0; i < _rows.length; i++) _ruleCard(i, p, t),
                const SizedBox(height: Space.s2),
                Row(children: [
                  Expanded(child: AppButton(key: const Key('scaleAdd'), label: 'Add a rule'.tr, icon: Icons.add_rounded, variant: AppButtonVariant.secondary, onPressed: _rows.length >= 6 ? null : () => setState(() => _rows.add(_Row(const ScaleRule(prefix: '23', mode: ScaleMode.weight))))),),
                  const SizedBox(width: Space.s2),
                  Expanded(child: AppButton(key: const Key('scaleSave'), label: 'Save changes'.tr, icon: Icons.check_rounded, loading: _saving, onPressed: _saving ? null : _save)),
                ]),
              ],
            ),
          ),
        ]),
        HubSection('Try a label'.tr, [
          Padding(
            padding: const EdgeInsets.all(Space.s3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppTextField(key: const Key('scaleTestBox'), label: 'Scan or enter barcode'.tr, controller: _test, onSubmitted: (_) => _runTest()),
                const SizedBox(height: Space.s2),
                AppButton(key: const Key('scaleTestRun'), label: 'Check'.tr, variant: AppButtonVariant.secondary, onPressed: _runTest),
                if (_testResult != null) Padding(padding: const EdgeInsets.only(top: Space.s2), child: Text(_testResult!, key: const Key('scaleTestResult'), style: t.body.copyWith(color: p.textPrimary))),
              ],
            ),
          ),
        ]),
        Obx(() {
          final c = _cache.collisions;
          return HubSection('Barcodes that look like a scale label'.tr, [
            Padding(
              padding: const EdgeInsets.all(Space.s3),
              child: c.isEmpty
                  ? Text('None found.'.tr, key: const Key('scaleNoCollisions'), style: t.body.copyWith(color: p.successFg))
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('These product barcodes start with a scale prefix, so the till would read them as scale labels. Change them in the product.'.tr, style: t.body.copyWith(color: p.warningFg)),
                      for (final x in c) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${x.sku} · ${x.barcode}', key: Key('scaleCollision_${x.barcode}'), style: t.amountSm.copyWith(color: p.textPrimary))),
                    ]),
            ),
          ]);
        }),
      ],
    );
  }

  Widget _ruleCard(int i, dynamic p, dynamic t) {
    final r = _rows[i];
    return Padding(
      padding: const EdgeInsets.only(top: Space.s3),
      child: AppCard(
        child: StatefulBuilder(builder: (context, set) {
          Widget num(String label, TextEditingController c, Key k) => SizedBox(width: 96, child: AppTextField(key: k, label: label, controller: c, keyboardType: TextInputType.number));
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                num('Prefix'.tr, r.prefix, Key('scalePrefix$i')),
                const SizedBox(width: Space.s2),
                ChoiceChip(key: Key('scaleMode$i'), label: Text(r.mode == ScaleMode.price ? 'Price'.tr : 'Weight'.tr), selected: true, onSelected: (_) => set(() => r.mode = r.mode == ScaleMode.price ? ScaleMode.weight : ScaleMode.price)),
                const Spacer(),
                IconButton(key: Key('scaleRemove$i'), tooltip: 'Remove'.tr, icon: const Icon(Icons.delete_outline_rounded), onPressed: () => setState(() => _rows.removeAt(i).dispose())),
              ]),
              const SizedBox(height: Space.s2),
              Wrap(spacing: Space.s2, runSpacing: Space.s2, children: [
                num('Item digits'.tr, r.item, Key('scaleItem$i')),
                num('Value digits'.tr, r.value, Key('scaleValue$i')),
                if (r.mode == ScaleMode.weight) num('Grams per step'.tr, r.unit, Key('scaleUnit$i')) else num('Price decimals'.tr, r.decimals, Key('scaleDecimals$i')),
              ]),
              SwitchListTile(key: Key('scaleInner$i'), contentPadding: EdgeInsets.zero, title: Text('Check digit after the item code'.tr), value: r.inner, onChanged: (v) => set(() => r.inner = v)),
            ],
          );
        }),
      ),
    );
  }
}
