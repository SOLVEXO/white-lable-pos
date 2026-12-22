import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/modules/pos_exchange/controllers/pos_exchange_controller.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/money.dart';

/// Exchange: 1) the items coming back, 2) the new items, 3) the difference and how it is settled, then ONE confirm.
class PosExchangeView extends StatelessWidget {
  PosExchangeView({super.key, PosExchangeController? controller}) : c = controller ?? Get.put(PosExchangeController());
  final PosExchangeController c;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(title: const Text('Exchange'), backgroundColor: p.background, foregroundColor: p.textPrimary, elevation: 0),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Obx(() {
              if (c.loading.value) return const Center(child: CircularProgressIndicator(key: Key('exchangeLoading')));
              final s = c.sale.value;
              if (s == null) return Center(child: Text(c.error.value ?? 'Not found', key: const Key('exchangeError')));
              if (!s.canRefund) {
                return Center(child: Padding(padding: const EdgeInsets.all(Space.s5), child: Text('This sale cannot be exchanged (${s.status}).', key: const Key('exchangeNotAllowed'), style: t.body.copyWith(color: p.textSecondary))));
              }
              return Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(Space.s4, Space.s2, Space.s4, Space.s4),
                      children: [
                        Text('${s.invoice?.number ?? s.saleNumber}  ·  ${Money.format(s.total, currency: s.currency, exponent: s.currencyExponent)}', key: const Key('exchangeSaleRef'), style: t.subtitle.copyWith(color: p.textSecondary)),
                        const SizedBox(height: Space.s3),
                        Text('1 · Coming back', style: t.title.copyWith(color: p.textPrimary)),
                        const SizedBox(height: Space.s2),
                        for (final i in s.items) _BackLine(c: c, item: i),
                        AppCard(
                          radius: Radii.rMd,
                          child: Row(children: [
                            Expanded(child: Text('The customer has the original receipt', style: t.body.copyWith(color: p.textPrimary))),
                            Switch(key: const Key('exchangeReceiptSwitch'), value: c.receiptPresented.value, onChanged: (v) => c.receiptPresented.value = v),
                          ]),
                        ),
                        const SizedBox(height: Space.s4),
                        Text('2 · New items', style: t.title.copyWith(color: p.textPrimary)),
                        const SizedBox(height: Space.s2),
                        AppTextField(key: const Key('exchangeSearch'), label: 'Search product or scan', onChanged: c.search),
                        const SizedBox(height: Space.s2),
                        for (final prod in c.found)
                          for (final v in prod.variants)
                            ListTile(
                              key: Key('exchangeFound_${v.variantId}'),
                              dense: true,
                              title: Text('${prod.name}${v.options.isEmpty ? '' : ' · ${v.options.map((o) => o.value).join(' / ')}'}', style: t.body.copyWith(color: p.textPrimary)),
                              trailing: Text(Money.format(v.price, currency: s.currency, exponent: s.currencyExponent), style: t.body.copyWith(color: p.textSecondary)),
                              onTap: () => c.addVariant(prod, v),
                            ),
                        for (final l in c.newLines)
                          Padding(
                            padding: const EdgeInsets.only(bottom: Space.s2),
                            child: AppCard(
                              key: Key('exchangeNew_${l.variant.variantId}'),
                              radius: Radii.rMd,
                              child: Obx(() => Row(children: [
                                    Expanded(child: Text(l.label, style: t.subtitle.copyWith(color: p.textPrimary))),
                                    QuantityStepper(key: Key('exchangeNewStepper_${l.variant.variantId}'), value: l.qty.value, min: 0, compact: true, onChanged: (v) => c.setNewQty(l, v)),
                                  ])),
                            ),
                          ),
                        const SizedBox(height: Space.s4),
                        Text('3 · Difference', style: t.title.copyWith(color: p.textPrimary)),
                        const SizedBox(height: Space.s2),
                        _Summary(c: c),
                        if (c.quoteProblem.value != null) Padding(padding: const EdgeInsets.only(top: Space.s2), child: Text(c.quoteProblem.value!, key: const Key('exchangeQuoteProblem'), style: t.body.copyWith(color: p.danger))),
                        if (c.error.value != null) Padding(padding: const EdgeInsets.only(top: Space.s3), child: Text(c.error.value!, key: const Key('exchangeProblem'), style: t.body.copyWith(color: p.danger))),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Space.s4, Space.s2, Space.s4, Space.s4),
                    child: AppButton(
                      key: const Key('confirmExchange'),
                      label: 'Confirm exchange',
                      icon: Icons.swap_horiz_rounded,
                      loading: c.processing.value,
                      onPressed: c.canConfirm ? () => _go(context) : null,
                    ),
                  ),
                ],
              );
            }),
          ),
        ),
      ),
    );
  }

  Future<void> _go(BuildContext context) async {
    if (await c.confirmExchange()) Get.off<void>(() => PosExchangeDoneView(c: c));
  }
}

class _BackLine extends StatelessWidget {
  const _BackLine({required this.c, required this.item});
  final PosExchangeController c;
  final PosSaleItemModel item;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final id = item.saleItemId ?? '';
    final left = item.refundableQty;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s2),
      child: AppCard(
        key: Key('exchangeBack_$id'),
        radius: Radii.rMd,
        child: Obx(() {
          final q = c.qty[id] ?? 0;
          final restock = c.restocks(id);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('${item.name}  ·  sold ${item.qty}${item.refundedQty > 0 ? ', returned ${item.refundedQty}' : ''}', style: t.subtitle.copyWith(color: left == 0 ? p.textMuted : p.textPrimary))),
              if (left == 0)
                const StatusBadge('Returned', tone: StatusTone.neutral)
              else
                QuantityStepper(
                  key: Key('exchangeBackStepper_$id'),
                  value: q,
                  min: 0,
                  compact: true,
                  onChanged: (v) {
                    c.setQty(id, v);
                    c.requote();
                  },
                ),
            ]),
            if (q > 0 && !item.isCustom) ...[
              Row(children: [
                Expanded(child: Text(restock ? 'Back on the shelf' : 'Not going back on the shelf', style: t.caption.copyWith(color: restock ? p.textSecondary : p.warningFg))),
                Switch(key: Key('exchangeRestock_$id'), value: restock, onChanged: (v) => c.setRestock(id, v)),
              ]),
              if (!restock) AppTextField(key: Key('exchangeRestockReason_$id'), label: 'Why? (damaged, opened…)', onChanged: (v) => c.restockReason[id] = v),
            ],
          ]);
        }),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.c});
  final PosExchangeController c;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return Obx(() {
      final back = c.estimateMinor;
      final nw = c.newTotalMinor;
      final net = c.netMinor;
      if (back == null || nw == null || net == null) {
        return AppCard(radius: Radii.rMd, color: p.fill, child: Text(c.quoting.value ? 'Pricing the new items…' : 'Pick the items coming back and add the new items.', key: const Key('exchangeSummaryHint'), style: t.body.copyWith(color: p.textSecondary)));
      }
      final headline = net > 0 ? 'Customer pays ${c.fmtAbs(net)}' : (net < 0 ? 'Store gives back ${c.fmtAbs(net)}' : 'Even exchange');
      return AppCard(
        key: const Key('exchangeSummary'),
        radius: Radii.rMd,
        color: p.fill,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text('Coming back', style: t.body.copyWith(color: p.textSecondary))), Text(c.fmtAbs(back), key: const Key('exchangeBackTotal'), style: t.body.copyWith(color: p.textPrimary))]),
          Row(children: [Expanded(child: Text('New items', style: t.body.copyWith(color: p.textSecondary))), Text(c.fmtAbs(nw), key: const Key('exchangeNewTotal'), style: t.body.copyWith(color: p.textPrimary))]),
          const Divider(),
          Text(headline, key: const Key('exchangeHeadline'), style: t.headline.copyWith(color: p.textPrimary)),
          const SizedBox(height: Space.s2),
          Wrap(spacing: Space.s2, children: [
            ChoiceChip(key: const Key('exchangeTenderCash'), label: const Text('Cash'), selected: c.tender.value == 'cash', onSelected: (_) => c.tender.value = 'cash'),
            ChoiceChip(key: const Key('exchangeTenderOther'), label: const Text('Bank / other'), selected: c.tender.value == 'other', onSelected: (_) => c.tender.value = 'other'),
          ]),
          if (net < 0) Padding(padding: const EdgeInsets.only(top: Space.s1), child: Text('The returned items are paid back to the original payment method (or store credit).', style: t.caption.copyWith(color: p.textMuted))),
          if (c.canChooseRefundTo)
            Wrap(spacing: Space.s2, children: [
              ChoiceChip(key: const Key('exchangeRefundOriginal'), label: const Text('Refund: original method'), selected: c.refundTo.value == 'original', onSelected: (_) => c.setRefundTo('original')),
              ChoiceChip(key: const Key('exchangeRefundCredit'), label: const Text('Refund: store credit'), selected: c.refundTo.value == 'store_credit', onSelected: (_) => c.setRefundTo('store_credit')),
            ]),
        ]),
      );
    });
  }
}

/// Done: both documents and the net.
class PosExchangeDoneView extends StatelessWidget {
  const PosExchangeDoneView({super.key, required this.c});
  final PosExchangeController c;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final d = c.exchange.value ?? const <String, dynamic>{};
    final sale = (d['sale'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final ret = (d['returned'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final note = (ret['creditNote'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final net = (d['netMinor'] as num?)?.toInt() ?? 0;
    final headline = net > 0 ? 'Customer pays ${c.fmtAbs(net)}' : (net < 0 ? 'Store gives back ${c.fmtAbs(net)}' : 'Even exchange');
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.s5, Space.s6, Space.s5, Space.s5),
              child: Column(children: [
                Container(width: 72, height: 72, decoration: BoxDecoration(color: p.successSoft, shape: BoxShape.circle), child: Icon(Icons.check_rounded, size: 38, color: p.success)),
                const SizedBox(height: Space.s4),
                Text('Exchange recorded', key: const Key('exchangeDoneTitle'), style: t.headline.copyWith(color: p.textPrimary)),
                const SizedBox(height: Space.s2),
                Text(headline, key: const Key('exchangeDoneNet'), style: t.title.copyWith(color: p.textPrimary)),
                const SizedBox(height: Space.s4),
                AppCard(
                  radius: Radii.rMd,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Returned · credit note ${note['number'] ?? '—'}', key: const Key('exchangeDoneCredit'), style: t.body.copyWith(color: p.textSecondary)),
                    Text(c.fmtAbs(((d['returnedMinor'] as num?) ?? 0).toInt()), style: t.amountMd),
                    const SizedBox(height: Space.s2),
                    Text('New sale · ${(sale['invoice'] as Map?)?['number'] ?? sale['saleNumber'] ?? '—'}', key: const Key('exchangeDoneSale'), style: t.body.copyWith(color: p.textSecondary)),
                    Text(c.fmtAbs(((d['newMinor'] as num?) ?? 0).toInt()), style: t.amountMd),
                  ]),
                ),
                const Spacer(),
                AppButton(key: const Key('exchangeDone'), label: 'Done', onPressed: () => Get.back<void>()),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
