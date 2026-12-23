import 'package:solvexo_pos/app/modules/seller_stores/controllers/seller_stores_controller.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:flutter/material.dart';
import 'package:solvexo_pos/utils/money.dart';
import 'package:get/get.dart';

class StoresStatsStrip extends StatelessWidget {
  final SellerStoresController controller;

  const StoresStatsStrip({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final fg = context.palette.onAccentFill;
    return Obx(
      () => Container(
        padding: const EdgeInsets.symmetric(vertical: Space.s3 + 2),
        decoration: BoxDecoration(
          color: fg.withValues(alpha: 0.12),
          borderRadius: Radii.rLg,
          border: Border.all(color: fg.withValues(alpha: 0.2)),
        ),
        child: IntrinsicHeight(
          child: Row(
            children: [
              _StatCell(value: '${controller.storeCount}', label: 'Stores'.tr),
              _VertLine(),
              _StatCell(
                value: '${controller.totalProducts}',
                label: 'Products'.tr,
              ),
              _VertLine(),
              _StatCell(
                value: _revenueLabel(controller),
                label: 'Revenue'.tr,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Revenue across the listed stores. Stores can be in different currencies, so amounts are never added across
/// currencies: one currency → its compact total; several → the total is hidden ("—").
String _revenueLabel(SellerStoresController c) {
  final totals = <String, double>{};
  for (final s in c.stores) {
    final code = (s.baseCurrency ?? Money.currency).toUpperCase();
    totals[code] = (totals[code] ?? 0) + s.totalSales;
  }
  if (totals.length > 1) return '—';
  final code = totals.keys.isEmpty ? Money.currency : totals.keys.first;
  return '${Money.symbol(code)}${_fmtRevenue(totals.values.fold(0.0, (a, b) => a + b))}';
}

/// Compact money label: 999.5 → "999.50", 12,340 → "12.3k".
String _fmtRevenue(double n) {
  if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k';
  return n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(2);
}

class _StatCell extends StatelessWidget {
  final String value;
  final String label;

  const _StatCell({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    final fg = context.palette.onAccentFill;
    final t = context.type;
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(value, style: t.amountMd.copyWith(color: fg)),
          const SizedBox(height: 2),
          Text(
            label,
            style: t.caption.copyWith(color: fg.withValues(alpha: 0.75)),
          ),
        ],
      ),
    );
  }
}

class _VertLine extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      color: context.palette.onAccentFill.withValues(alpha: 0.25),
    );
  }
}
