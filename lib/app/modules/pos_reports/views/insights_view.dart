import 'package:solvexo_pos/utils/qty_format.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';
import 'package:solvexo_pos/app/data/insights/insights_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_supply_models.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/online_gate.dart';
import 'package:solvexo_pos/app/modules/pos_inventory/views/inv_widgets.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// L11 — what to do next (managers / owner): best sellers, what to reorder (→ a DRAFT purchase order), slow movers, dead stock, thin margins,
/// and the owner's opt-in end-of-day e-mail. Read online; nothing here changes stock or orders anything.
class InsightsView extends StatefulWidget {
  const InsightsView({super.key, this.repository, this.storeId});
  final PosRepository? repository;
  final String? storeId;
  @override
  State<InsightsView> createState() => _InsightsViewState();
}

class _InsightsViewState extends State<InsightsView> {
  late final PosRepository _repo = widget.repository ?? PosRepository();
  Insights? _data;
  bool _loading = true, _busy = false;
  String? _error;
  ({bool enabled, String? to, int hour, bool canEdit})? _email;
  final _to = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _to.dispose();
    super.dispose();
  }

  Future<String> _sid() async =>
      widget.storeId ?? (await AppPreferences.getStoreId()) ?? '';

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final sid = await _sid();
    final d = await _repo.insights(sid);
    final e = await _repo.getInsightsEmail(sid);
    if (!mounted) return;
    setState(() {
      _data = d;
      _email = e;
      _to.text = e?.to ?? '';
      _loading = false;
      if (d == null) {
        _error = 'Insights need an internet connection and a manager sign-in.'.tr;
      }
    });
  }

  Future<void> _saveEmail(bool enabled, {int? hour}) async {
    final sid = await _sid();
    setState(() => _busy = true);
    final r = await _repo.putInsightsEmail(
      sid,
      enabled: enabled,
      to: _to.text.trim(),
      hour: hour ?? _email?.hour ?? 21,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.success) {
      CustomAppSnackbar.warning(r.message ?? 'Could not save.'.tr);
      return;
    }
    final saved = enabled
        ? 'End-of-day e-mail is on.'.tr
        : 'End-of-day e-mail is off.'.tr;
    CustomAppSnackbar.success(saved);
    await _load();
  }

  Future<void> _draftPo() async {
    final d = _data;
    if (d == null || d.draftPoLines().isEmpty) return;
    if (!await OnlineGate.available()) {
      CustomAppSnackbar.warning('Needs internet.'.tr);
      return;
    }
    final sid = await _sid();
    final list = await _repo.getSuppliers(sid);
    if (!mounted) return;
    if (list == null || list.suppliers.isEmpty) {
      CustomAppSnackbar.warning(
        'Add a supplier first (More → Suppliers & purchase orders).'.tr,
      );
      return;
    }
    final sup = await AppBottomSheet.showGet<Supplier>(
      _SupplierPick(list.suppliers),
      title: 'Order from which supplier?'.tr,
    );
    if (sup == null || !mounted) return;
    setState(() => _busy = true);
    final lines = d.draftPoLines();
    final byVariant = {for (final r in d.reorder) r.variantId: r};
    final allCosted = lines.every(
      (l) => (byVariant[l.variantId]?.unitCostMinor ?? 0) > 0,
    );
    // With costs: our own lines. Without (the owner hides costs from managers): the server drafts from its own low-stock list.
    final r = allCosted
        ? await _repo.createSupplyOrder(sid, {
            'supplierId': sup.id,
            'items': [
              for (final l in lines)
                {
                  'variantId': l.variantId,
                  'quantityOrdered': l.qty,
                  'unitCostMinor': byVariant[l.variantId]!.unitCostMinor,
                },
            ],
            'notes': 'From insights: reorder suggestions',
          })
        : await _repo.draftPoFromLowStock(
            sid,
            sup.id,
            variantIds: [for (final l in lines) l.variantId],
          );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.success || r.order == null) {
      CustomAppSnackbar.warning(
        r.message ?? 'Could not create the draft order.'.tr,
      );
      return;
    }
    CustomAppSnackbar.success(
      'Draft order @a0 created — review it before sending.'.trParams({
        'a0': r.order!.poNumber,
      }),
    );
    Get.toNamed(Routes.posSupplyOrder, arguments: {'orderId': r.order!.id});
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InvScaffold(
      title: 'Insights'.tr,
      maxWidth: 900,
      actions: [
        IconButton(
          key: const Key('insightsRefresh'),
          tooltip: 'Refresh'.tr,
          icon: const Icon(Icons.refresh_rounded),
          onPressed: _load,
        ),
      ],
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(key: Key('insightsLoading')),
            )
          : _data == null
          ? InvErrorState(message: _error ?? '', onRetry: _load)
          : ListView(
              key: const Key('insightsBody'),
              padding: const EdgeInsets.fromLTRB(
                Space.s4,
                Space.s2,
                Space.s4,
                Space.s8,
              ),
              children: [
                Text(
                  'Last @a0 days'.trParams({'a0': '${_data!.days}'}),
                  style: context.type.caption.copyWith(color: p.textSecondary),
                ),
                if (_data!.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(Space.s4),
                    child: Text(
                      'Nothing to show yet — insights appear after a few days of sales.'
                          .tr,
                    ),
                  ),
                if (_data!.reorder.isEmpty && !_data!.isEmpty)
                  Padding(
                    key: const Key('noReorderWhy'),
                    padding: const EdgeInsets.symmetric(vertical: Space.s3),
                    child: Text(
                      'No reorder suggestions: nothing is at its reorder point or has less than @a0 days of stock left at its recent selling speed. Set a reorder point on a product to be warned earlier.'.trParams({'a0': '${_data!.leadDays}'}),
                      style: context.type.body.copyWith(color: p.textSecondary),
                    ),
                  ),
                if (_data!.reorder.isNotEmpty)
                  _Section(
                    title: 'Reorder soon'.tr,
                    children: [
                      for (final r in _data!.reorder)
                        _Row(
                          title: r.name,
                          detail:
                              '${'In stock'.tr}: ${formatQty(r.stock, unit: r.unit)}${r.daysOfCover == null ? '' : ' · ${'@a0 days left'.trParams({'a0': '${r.daysOfCover}'})}'}',
                          trailing: '+${formatQty(r.suggestedQty, unit: r.unit)}',
                        ),
                      const SizedBox(height: Space.s2),
                      AppButton(
                        key: const Key('createDraftPo'),
                        label: 'Create draft purchase order'.tr,
                        icon: Icons.local_shipping_outlined,
                        loading: _busy,
                        onPressed: _draftPo,
                      ),
                    ],
                  ),
                if (_data!.bestSellers.isNotEmpty)
                  _Section(
                    title: 'Best sellers'.tr,
                    children: [
                      for (final n in _data!.bestSellers)
                        _Row(title: n.name, trailing: '×${formatQty(n.qty, unit: n.unit)}'),
                    ],
                  ),
                if (_data!.slowMovers.isNotEmpty)
                  _Section(
                    title: 'Slow movers'.tr,
                    children: [
                      for (final n in _data!.slowMovers)
                        _Row(
                          title: n.name,
                          detail: n.detail?.tr,
                          trailing: formatQty(n.qty, unit: n.unit),
                        ),
                    ],
                  ),
                if (_data!.deadStock.isNotEmpty)
                  _Section(
                    title: 'Not selling'.tr,
                    children: [
                      for (final n in _data!.deadStock)
                        _Row(
                          title: n.name,
                          detail: 'No sales'.tr,
                          trailing: formatQty(n.qty, unit: n.unit),
                        ),
                    ],
                  ),
                if (_data!.costsHidden)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.s3),
                    child: Text(
                      'Margins are hidden by the owner.'.tr,
                      style: context.type.caption.copyWith(
                        color: p.textSecondary,
                      ),
                    ),
                  )
                else if (_data!.marginAlerts.isNotEmpty)
                  _Section(
                    title: 'Thin margins'.tr,
                    children: [
                      for (final n in _data!.marginAlerts)
                        _Row(title: n.name, detail: n.detail, trailing: ''),
                    ],
                  ),
                if (_email != null) _emailCard(context),
              ],
            ),
    );
  }

  Widget _emailCard(BuildContext context) {
    final e = _email!;
    return _Section(
      title: 'End-of-day e-mail'.tr,
      children: [
        Text(
          'Get a short summary of the day by e-mail every evening. Only the owner can change this.'
              .tr,
          style: context.type.caption.copyWith(
            color: context.palette.textSecondary,
          ),
        ),
        const SizedBox(height: Space.s2),
        TextField(
          key: const Key('insightsEmailTo'),
          controller: _to,
          enabled: e.canEdit,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(labelText: 'Send to'.tr),
        ),
        if (!e.canEdit)
          ListTile(
            key: const Key('insightsEmailHourReadOnly'),
            contentPadding: EdgeInsets.zero,
            title: Text('Send at'.tr),
            trailing: Text(_hourText(e.hour)),
          )
        else
          DropdownButtonFormField<int>(
            key: Key('insightsEmailHour_${e.hour}'),
            initialValue: e.hour,
            decoration: InputDecoration(labelText: 'Send at'.tr),
            items: [
              for (var h = 0; h < 24; h++)
                DropdownMenuItem(value: h, child: Text(_hourText(h))),
            ],
            onChanged: _busy
                ? null
                : (h) => h == null || h == e.hour
                      ? null
                      : _saveEmail(e.enabled, hour: h),
          ),
        SwitchListTile.adaptive(
          key: const Key('insightsEmailSwitch'),
          contentPadding: EdgeInsets.zero,
          title: Text('Send every evening'.tr),
          value: e.enabled,
          onChanged: !e.canEdit || _busy ? null : _saveEmail,
        ),
      ],
    );
  }
}

class _SupplierPick extends StatelessWidget {
  const _SupplierPick(this.suppliers);
  final List<Supplier> suppliers;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final s in suppliers)
        ListTile(
          key: Key('pickSupplier_${s.id}'),
          title: Text(s.name),
          onTap: () => Get.back(result: s),
        ),
    ],
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.s4),
    child: AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: context.type.label),
          const SizedBox(height: Space.s2),
          ...children,
        ],
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.title, this.detail, required this.trailing});
  final String title, trailing;
  final String? detail;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: Space.s1),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title),
              if (detail != null)
                Text(
                  detail!,
                  style: context.type.caption.copyWith(
                    color: context.palette.textSecondary,
                  ),
                ),
            ],
          ),
        ),
        Text(trailing, style: context.type.label),
      ],
    ),
  );
}

/// The home summary card: today's end-of-day line from the server, opens the Insights screen. Hidden for anyone it does not answer for.
class InsightsHomeCard extends StatefulWidget {
  const InsightsHomeCard({super.key, this.repository, this.storeId});
  final PosRepository? repository;
  final String? storeId;
  @override
  State<InsightsHomeCard> createState() => _InsightsHomeCardState();
}

class _InsightsHomeCardState extends State<InsightsHomeCard> {
  String? _text;
  @override
  void initState() {
    super.initState();
    () async {
      final t = await (widget.repository ?? PosRepository()).dailySummaryText(
        widget.storeId ?? (await AppPreferences.getStoreId()) ?? '',
      );
      if (mounted && t != null && t.isNotEmpty) setState(() => _text = t);
    }();
  }

  @override
  Widget build(BuildContext context) {
    if (_text == null) return const SizedBox.shrink();
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: Space.s3),
      child: AppCard(
        key: const Key('insightsHomeCard'),
        radius: Radii.rMd,
        onTap: () => Get.toNamed(Routes.posInsights),
        child: Row(
          children: [
            Icon(Icons.lightbulb_outline_rounded, size: 18, color: p.accentFg),
            const SizedBox(width: Space.s2),
            Expanded(
              child: Text(
                _text!,
                style: context.type.caption.copyWith(color: p.textPrimary),
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: p.textMuted),
          ],
        ),
      ),
    );
  }
}

String _hourText(int h) => '${h.toString().padLeft(2, '0')}:00';
