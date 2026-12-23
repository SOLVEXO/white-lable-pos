import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/modules/pos_inventory/views/inv_widgets.dart';
import 'package:solvexo_pos/app/modules/pos_reports/controllers/price_differences_controller.dart';
import 'package:solvexo_pos/app/modules/pos_reports/controllers/reports_common.dart';
import 'package:solvexo_pos/app/modules/pos_reports/views/report_widgets.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/money.dart';

/// L1 "Price differences": sales the till priced from its own copy of the catalogue where the server's current prices differ.
/// The customer paid the sold price; this is for the owner to see where prices were stale or tampered with.
class PriceDifferencesView extends StatefulWidget {
  const PriceDifferencesView({super.key, this.controller});
  final PriceDifferencesController? controller;
  @override
  State<PriceDifferencesView> createState() => _PriceDifferencesViewState();
}

class _PriceDifferencesViewState extends State<PriceDifferencesView> {
  late final String _tag = 'priceDiff_${identityHashCode(this)}';
  late final PriceDifferencesController c = widget.controller ?? Get.put(PriceDifferencesController(), tag: _tag);

  @override
  void dispose() {
    if (widget.controller == null) Get.delete<PriceDifferencesController>(tag: _tag);
    super.dispose();
  }

  static String _minor(num minor, String currency, int exp) {
    var d = 1.0;
    for (var i = 0; i < exp; i++) {
      d *= 10;
    }
    return Money.format(minor / d, currency: currency, exponent: exp);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return InvScaffold(
      title: 'Price differences'.tr,
      body: Obx(() {
        if (!reportsOnlineRx().value && c.sales.isEmpty) return const ReportsNeedsInternet(subject: 'Price differences');
        if (c.loading.value && c.sales.isEmpty) return const Center(child: CircularProgressIndicator(key: Key('priceDiffLoading')));
        if (c.error.value != null && c.sales.isEmpty) return InvErrorState(message: c.error.value!, onRetry: c.load);
        return NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.pixels >= n.metrics.maxScrollExtent - 200) c.loadMore();
            return false;
          },
          child: ListView(
            key: const Key('priceDiffList'),
            padding: const EdgeInsets.fromLTRB(Space.s4, Space.s2, Space.s4, Space.s8),
            children: [
              Row(children: [
                Expanded(
                  child: Text('Sales priced on the till that the server would have priced differently. Customers always paid the sold price.'.tr, style: t.caption.copyWith(color: p.textSecondary)),
                ),
              ]),
              SwitchListTile(
                key: const Key('priceDiffAlertOnly'),
                contentPadding: EdgeInsets.zero,
                title: Text('Only above the alert limit'.tr),
                value: c.alertOnly.value,
                onChanged: c.setAlertOnly,
              ),
              if (c.sales.isEmpty)
                EmptyState(key: Key('priceDiffEmpty'), icon: Icons.price_check_rounded, title: 'No differences'.tr, message: 'Every sale matched the server\'s prices.'.tr)
              else
                for (final s in c.sales) _row(s),
              if (c.loadingMore.value)
                const Center(
                  child: Padding(padding: EdgeInsets.all(Space.s3), child: CircularProgressIndicator(strokeWidth: 2)),
                ),
            ],
          ),
        );
      }),
    );
  }

  Widget _row(Map<String, dynamic> s) {
    final pd = (s['priceDifference'] as Map?)?.cast<String, dynamic>() ?? const {};
    final currency = (s['currency'] as String?) ?? '';
    final exp = (s['currencyExponent'] as num?)?.toInt() ?? 2;
    final diff = (pd['differenceMinor'] as num?)?.toInt() ?? 0;
    final alert = pd['alert'] == true;
    final when = DateTime.tryParse('${s['createdAt']}')?.toLocal();
    final number = (s['saleNumber'] as String?)?.isNotEmpty == true ? s['saleNumber'] as String : ((s['provisionalNumber'] as String?) ?? 'Sale');
    return ReportRow(
      key: Key('priceDiff_${s['_id']}'),
      title: number,
      subtitle: [
        if (when != null) '${when.day}/${when.month} ${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}',
        if ((s['employeeName'] as String?)?.isNotEmpty == true) s['employeeName'] as String,
      ].join(' · '),
      value: '${diff > 0 ? '+' : ''}${_minor(diff, currency, exp)}',
      detail: alert ? 'Above the alert limit' : 'Within the limit',
    );
  }
}
