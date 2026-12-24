import 'package:flutter/material.dart';
import 'package:solvexo_pos/app/modules/pos_returns/views/weight_return_field.dart';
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
      appBar: AppBar(title: Text('Exchange'.tr), backgroundColor: p.background, foregroundColor: p.textPrimary, elevation: 0),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Obx(() {
              if (c.loading.value) return const Center(child: CircularProgressIndicator(key: Key('exchangeLoading')));
              final s = c.sale.value;
              if (s == null) return _FindSale(c: c);
              if (!s.canRefund) {
                return Center(child: Padding(padding: const EdgeInsets.all(Space.s5), child: Text('This sale cannot be exchanged (@a0).'.trParams({'a0': s.status}), key: const Key('exchangeNotAllowed'), style: t.body.copyWith(color: p.textSecondary))));
              }
              return Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(Space.s4, Space.s2, Space.s4, Space.s4),
                      children: [
                        Row(children: [
                          Expanded(child: Text('${s.invoice?.number ?? s.saleNumber}  ·  ${Money.format(s.total, currency: s.currency, exponent: s.currencyExponent)}', key: const Key('exchangeSaleRef'), style: t.subtitle.copyWith(color: p.textSecondary))),
                          TextButton(key: const Key('exchangeChangeSale'), onPressed: c.processing.value ? null : c.changeSale, child: Text('Change sale'.tr)),
                        ]),
                        const SizedBox(height: Space.s3),
                        Text('1 · Coming back'.tr, style: t.title.copyWith(color: p.textPrimary)),
                        const SizedBox(height: Space.s2),
                        for (final i in s.items) _BackLine(c: c, item: i),
                        AppCard(
                          radius: Radii.rMd,
                          child: Row(children: [
                            Expanded(child: Text('The customer has the original receipt'.tr, style: t.body.copyWith(color: p.textPrimary))),
                            Switch(key: const Key('exchangeReceiptSwitch'), value: c.receiptPresented.value, onChanged: (v) => c.receiptPresented.value = v),
                          ]),
                        ),
                        const SizedBox(height: Space.s4),
                        Text('2 · New items'.tr, style: t.title.copyWith(color: p.textPrimary)),
                        const SizedBox(height: Space.s2),
                        AppTextField(key: const Key('exchangeSearch'), label: 'Search product or scan'.tr, onChanged: c.search),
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
                        Text('3 · Difference'.tr, style: t.title.copyWith(color: p.textPrimary)),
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
                      label: 'Confirm exchange'.tr,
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
    final left = item.refundableUnits;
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
              Expanded(child: Text(item.isWeighed ? '${item.name}  ·  ${weighedSoldText(item)}' : '${item.name}  ·  sold ${item.qty}${item.refundedQty > 0 ? ', returned ${item.refundedQty}' : ''}', style: t.subtitle.copyWith(color: left == 0 ? p.textMuted : p.textPrimary))),
              if (left == 0)
                const StatusBadge('Returned', tone: StatusTone.neutral)
              else if (item.isWeighed)
                const SizedBox.shrink()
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
            if (item.isWeighed && left > 0)
              WeightReturnField(
                id: id,
                maxGrams: left,
                grams: q,
                idPrefix: 'exchangeWeight',
                onGrams: (g) {
                  c.setQty(id, g);
                  c.requote();
                },
              ),
            if (q > 0 && !item.isCustom) ...[
              Row(children: [
                Expanded(child: Text(restock ? 'Back on the shelf'.tr : 'Not going back on the shelf'.tr, style: t.caption.copyWith(color: restock ? p.textSecondary : p.warningFg))),
                Switch(key: Key('exchangeRestock_$id'), value: restock, onChanged: (v) => c.setRestock(id, v)),
              ]),
              if (!restock) AppTextField(key: Key('exchangeRestockReason_$id'), label: 'Why? (damaged, opened…)'.tr, onChanged: (v) => c.restockReason[id] = v),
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
        return AppCard(radius: Radii.rMd, color: p.fill, child: Text(c.quoting.value ? 'Pricing the new items…'.tr : 'Pick the items coming back and add the new items.'.tr, key: const Key('exchangeSummaryHint'), style: t.body.copyWith(color: p.textSecondary)));
      }
      final headline = net > 0 ? 'Customer pays ${c.fmtAbs(net)}' : (net < 0 ? 'Store gives back ${c.fmtAbs(net)}' : 'Even exchange');
      return AppCard(
        key: const Key('exchangeSummary'),
        radius: Radii.rMd,
        color: p.fill,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text('Coming back'.tr, style: t.body.copyWith(color: p.textSecondary))), Text(c.fmtAbs(back), key: const Key('exchangeBackTotal'), style: t.body.copyWith(color: p.textPrimary))]),
          Row(children: [Expanded(child: Text('New items'.tr, style: t.body.copyWith(color: p.textSecondary))), Text(c.fmtAbs(nw), key: const Key('exchangeNewTotal'), style: t.body.copyWith(color: p.textPrimary))]),
          const Divider(),
          Text(headline, key: const Key('exchangeHeadline'), style: t.headline.copyWith(color: p.textPrimary)),
          const SizedBox(height: Space.s2),
          const SizedBox(height: Space.s2),
          if (net > 0) _PayDifference(c: c),
          if (net < 0) ...[
            Text('The store gives back @a0 — the returned items cover the new ones first (exchange credit), the rest is paid back:'.trParams({'a0': c.fmtAbs(net)}), style: t.caption.copyWith(color: p.textMuted)),
            Wrap(spacing: Space.s2, children: [
              ChoiceChip(key: const Key('exchangeRefundOriginal'), label: Text('Original method'.tr), selected: c.refundChoice.value == 'original', onSelected: (_) => c.setRefundChoice('original')),
              ChoiceChip(key: const Key('exchangeRefundCash'), label: Text('Cash'.tr), selected: c.refundChoice.value == 'cash', onSelected: (_) => c.setRefundChoice('cash')),
              if (c.canChooseRefundTo) ChoiceChip(key: const Key('exchangeRefundCredit'), label: Text('Store credit'.tr), selected: c.refundChoice.value == 'store_credit', onSelected: (_) => c.setRefundChoice('store_credit')),
            ]),
          ],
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
                Text('Exchange recorded'.tr, key: const Key('exchangeDoneTitle'), style: t.headline.copyWith(color: p.textPrimary)),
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
                    if (((d['exchangeCreditMinor'] as num?) ?? 0) > 0) ...[
                      const SizedBox(height: Space.s2),
                      Text('Exchange credit ${c.fmtAbs(((d['exchangeCreditMinor'] as num?) ?? 0).toInt())} (from ${c.receipt?.fromSaleNumber ?? 'the original sale'})', key: const Key('exchangeDoneCreditLine'), style: t.body.copyWith(color: p.textSecondary)),
                    ],
                    if (((d['paidMinor'] as num?) ?? 0) > 0) Text('Paid by the customer ${c.fmtAbs(((d['paidMinor'] as num?) ?? 0).toInt())}', key: const Key('exchangeDonePaid'), style: t.body.copyWith(color: p.textSecondary)),
                    if (((d['refundedMinor'] as num?) ?? 0) > 0) Text('Paid back ${c.fmtAbs(((d['refundedMinor'] as num?) ?? 0).toInt())}', key: const Key('exchangeDoneRefunded'), style: t.body.copyWith(color: p.textSecondary)),
                  ]),
                ),
                const SizedBox(height: Space.s3),
                AppButton(key: const Key('exchangePrint'), label: 'Print exchange receipt'.tr, icon: Icons.print_outlined, variant: AppButtonVariant.secondary, onPressed: c.printReceipt),
                Obx(() => c.printNote.value == null ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(top: Space.s2), child: Text(c.printNote.value!, key: const Key('exchangePrintNote'), style: t.caption.copyWith(color: p.textMuted)))),
                const Spacer(),
                AppButton(key: const Key('exchangeDone'), label: 'Done'.tr, onPressed: () => Get.back<void>()),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Find the sale to exchange by receipt number (R1-000123, OFF-…, INV-…, CN-…).
class _FindSale extends StatelessWidget {
  const _FindSale({required this.c});
  final PosExchangeController c;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return ListView(
      padding: const EdgeInsets.all(Space.s4),
      children: [
        Text('Find the sale'.tr, style: t.title.copyWith(color: p.textPrimary)),
        const SizedBox(height: Space.s2),
        AppTextField(key: const Key('exchangeFind'), label: 'Receipt no. (R1-000123, OFF-…, INV-…, CN-…)'.tr, textInputAction: TextInputAction.search, onSubmitted: c.findSale),
        const SizedBox(height: Space.s2),
        Obx(() {
          if (c.finding.value) return const Center(child: Padding(padding: EdgeInsets.all(Space.s3), child: CircularProgressIndicator(key: Key('exchangeFinding'))));
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (c.findMessage.value != null) Text(c.findMessage.value!, key: const Key('exchangeFindMessage'), style: t.body.copyWith(color: p.textSecondary)),
            for (final s in c.foundSales)
              ListTile(
                key: Key('exchangeFound_sale_${s.id}'),
                title: Text('${s.invoice?.number ?? s.saleNumber}  ·  ${Money.format(s.total, currency: s.currency, exponent: s.currencyExponent)}', style: t.body.copyWith(color: p.textPrimary)),
                subtitle: Text(s.customerName.isEmpty ? 'Walk-in'.tr : s.customerName),
                onTap: () => c.pickSale(s),
              ),
          ]);
        }),
      ],
    );
  }
}

/// How the customer pays the difference: cash, card on the bank terminal (approval code + last 4), bank / other — or a split.
class _PayDifference extends StatelessWidget {
  const _PayDifference({required this.c});
  final PosExchangeController c;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return Obx(() {
      final split = c.split.value;
      final method = split ? c.splitMethod.value : c.payMethod.value;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('The customer pays the difference with'.tr, style: t.caption.copyWith(color: p.textMuted)),
        Wrap(spacing: Space.s2, children: [
          ChoiceChip(key: const Key('exchangeTenderCash'), label: Text('Cash'.tr), selected: !split && c.payMethod.value == 'cash', onSelected: (_) { c.split.value = false; c.payMethod.value = 'cash'; }),
          ChoiceChip(key: const Key('exchangeTenderCard'), label: Text('Card'.tr), selected: !split && c.payMethod.value == 'card', onSelected: (_) { c.split.value = false; c.payMethod.value = 'card'; }),
          ChoiceChip(key: const Key('exchangeTenderOther'), label: Text('Bank / other'.tr), selected: !split && c.payMethod.value == 'other', onSelected: (_) { c.split.value = false; c.payMethod.value = 'other'; }),
          ChoiceChip(key: const Key('exchangeTenderSplit'), label: Text('Split'.tr), selected: split, onSelected: (_) => c.split.value = true),
        ]),
        if (split) ...[
          const SizedBox(height: Space.s1),
          Wrap(spacing: Space.s2, children: [
            ChoiceChip(key: const Key('exchangeSplitCard'), label: Text('Cash + card'.tr), selected: c.splitMethod.value == 'card', onSelected: (_) => c.splitMethod.value = 'card'),
            ChoiceChip(key: const Key('exchangeSplitOther'), label: Text('Cash + bank / other'.tr), selected: c.splitMethod.value == 'other', onSelected: (_) => c.splitMethod.value = 'other'),
          ]),
          AppTextField(key: const Key('exchangeSplitAmount'), label: '${c.splitMethod.value == 'card' ? 'Card'.tr : 'Bank / other'} part', keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (v) => c.splitAmount.value = double.tryParse(v)),
        ],
        if (method == 'card') ...[
          AppTextField(key: const Key('exchangeApproval'), label: 'Approval code (from the card slip)'.tr, onChanged: (v) => c.approvalCode.value = v),
          AppTextField(key: const Key('exchangeLast4'), label: 'Last 4 digits'.tr, keyboardType: TextInputType.number, onChanged: (v) => c.last4.value = v),
        ],
        if (method == 'other') AppTextField(key: const Key('exchangeReference'), label: 'Transfer reference'.tr, onChanged: (v) => c.reference.value = v),
        if (!split ? c.payMethod.value == 'cash' : true)
          AppTextField(key: const Key('exchangeHanded'), label: 'Cash handed over (optional)'.tr, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (v) => c.handed.value = double.tryParse(v)),
      ]);
    });
  }
}
