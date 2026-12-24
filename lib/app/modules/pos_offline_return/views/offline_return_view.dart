import 'package:flutter/material.dart';
import 'package:solvexo_pos/utils/sale_ledger.dart';
import 'package:solvexo_pos/app/modules/pos_returns/views/weight_return_field.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/modules/pos_offline_return/controllers/offline_return_controller.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/money.dart';

/// L2.2 — Return / Exchange WITHOUT the internet, from the till's own sale ledger. (See [OfflineReturnController].)
class OfflineReturnView extends StatelessWidget {
  OfflineReturnView({super.key, OfflineReturnController? controller, bool exchange = false, ExchangeSeed? seed}) : c = controller ?? Get.put(OfflineReturnController(exchange: exchange, seed: seed));
  final OfflineReturnController c;

  static const reasons = {'wrong_item': 'Wrong item', 'damaged': 'Damaged', 'changed_mind': 'Changed mind', 'other': 'Other'};

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final title = c.exchange ? 'Exchange (offline)' : 'Return (offline)';
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(title: Text(title), backgroundColor: p.background, foregroundColor: p.textPrimary, elevation: 0),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Obx(() {
              if (c.receipt.value != null) return _Done(c: c);
              final s = c.sale.value;
              if (s == null) return _Find(c: c);
              final exp = s.exponent;
              String m(int v) => Money.format(Money.fromMinor(v, exp), currency: s.currency, exponent: exp);
              return Column(children: [
                Expanded(
                  child: ListView(padding: const EdgeInsets.fromLTRB(Space.s4, Space.s2, Space.s4, Space.s4), children: [
                    Row(children: [
                      Expanded(child: Text('${s.serverNumber ?? s.localNumber ?? s.key}  ·  ${m(s.totalMinor)}', key: const Key('orSaleRef'), style: t.title.copyWith(color: p.textPrimary))),
                      TextButton(key: const Key('orChangeSale'), onPressed: c.processing.value ? null : c.changeSale, child: Text('Change sale'.tr)),
                    ]),
                    const SizedBox(height: Space.s2),
                    Text('Coming back'.tr, style: t.title.copyWith(color: p.textPrimary)),
                    const SizedBox(height: Space.s2),
                    for (final l in s.lines)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.s2),
                        child: AppCard(
                          key: Key('orLine_${l.index}'),
                          radius: Radii.rMd,
                          child: Row(children: [
                            Expanded(child: Text(_lineText(l, m), style: t.body.copyWith(color: p.textPrimary))),
                            if (l.weighed)
                              WeightReturnField(id: '${l.index}', idPrefix: 'orWeight', maxGrams: l.returnable, grams: c.qty[l.index] ?? 0, onGrams: (g) => c.setQty(l.index, g))
                            else
                              QuantityStepper(key: Key('orStepper_${l.index}'), value: c.qty[l.index] ?? 0, min: 0, max: l.returnable, compact: true, onChanged: (v) => c.setQty(l.index, v)),
                          ]),
                        ),
                      ),
                    Wrap(spacing: Space.s2, children: [
                      for (final r in OfflineReturnView.reasons.entries) ChoiceChip(key: Key('orReason_${r.key}'), label: Text(r.value), selected: c.reasonCode.value == r.key, onSelected: (_) => c.reasonCode.value = r.key),
                    ]),
                    AppCard(
                      radius: Radii.rMd,
                      child: Row(children: [
                        Expanded(child: Text('The customer has the original receipt'.tr, style: t.body.copyWith(color: p.textPrimary))),
                        Switch(key: const Key('orReceiptSwitch'), value: c.receiptPresented.value, onChanged: c.setReceiptPresented),
                      ]),
                    ),
                    AppCard(
                      radius: Radii.rMd,
                      child: Row(children: [
                        Expanded(child: Text('Put the returned items back on the shelf'.tr, style: t.body.copyWith(color: p.textPrimary))),
                        Switch(key: const Key('orRestockSwitch'), value: c.restock.value, onChanged: (v) => c.restock.value = v),
                      ]),
                    ),
                    if (c.exchange) ...[
                      const SizedBox(height: Space.s4),
                      Text('New items'.tr, style: t.title.copyWith(color: p.textPrimary)),
                      const SizedBox(height: Space.s2),
                      AppTextField(key: const Key('orSearch'), label: 'Search product or scan'.tr, onChanged: c.search),
                      for (final prod in c.results)
                        for (final v in prod.variants)
                          ListTile(key: Key('orFound_${v.variantId}'), dense: true, title: Text('${prod.name}${v.options.isEmpty ? '' : ' · ${v.options.map((o) => o.value).join(' / ')}'}', style: t.body.copyWith(color: p.textPrimary)), trailing: Text(Money.format(v.price, currency: s.currency, exponent: exp), style: t.body.copyWith(color: p.textSecondary)), onTap: () => c.addVariant(prod, v)),
                      for (final l in c.newLines)
                        Padding(
                          padding: const EdgeInsets.only(bottom: Space.s2),
                          child: AppCard(
                            key: Key('orNew_${l.variant.variantId}'),
                            radius: Radii.rMd,
                            child: Obx(() => Row(children: [
                                  Expanded(child: Text(l.label, style: t.subtitle.copyWith(color: p.textPrimary))),
                                  QuantityStepper(key: Key('orNewStepper_${l.variant.variantId}'), value: l.qty.value, min: 0, compact: true, onChanged: (v) => c.setNewQty(l, v)),
                                ])),
                          ),
                        ),
                    ],
                    const SizedBox(height: Space.s4),
                    AppCard(
                      key: const Key('orSummary'),
                      radius: Radii.rMd,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        _row(t, p, 'Credit for the returned items', c.creditMinor == null ? '—' : m(c.creditMinor!), key: const Key('orCredit')),
                        if (c.exchange) _row(t, p, 'New items', m(c.newTotalMinor)),
                        if (c.exchange && c.netMinor != null)
                          _row(t, p, c.netMinor! > 0 ? 'Customer pays (cash)' : c.netMinor! < 0 ? 'Pay back (cash)' : 'Even', c.netMinor! == 0 ? '' : m(c.netMinor!.abs()), key: const Key('orNet'))
                        else if (!c.exchange && c.creditMinor != null)
                          _row(t, p, 'Cash refund', m(c.creditMinor!), key: const Key('orRefund')),
                      ]),
                    ),
                    if (c.exchange && (c.netMinor ?? 0) > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: Space.s2),
                        child: Wrap(spacing: Space.s2, children: [
                          for (final mth in const ['cash', 'card', 'other']) ChoiceChip(key: Key('orPay_$mth'), label: Text(mth == 'cash' ? 'Cash'.tr : mth == 'card' ? 'Card'.tr : 'Bank / other'.tr), selected: c.payMethod.value == mth, onSelected: (_) => c.setPayMethod(mth)),
                        ]),
                      ),
                    if (c.problem.value != null) Padding(padding: const EdgeInsets.only(top: Space.s3), child: Text(c.problem.value!, key: const Key('orProblem'), style: t.body.copyWith(color: p.danger))),
                    if (c.error.value != null) Padding(padding: const EdgeInsets.only(top: Space.s3), child: Text(c.error.value!, key: const Key('orError'), style: t.body.copyWith(color: p.danger))),
                    Padding(
                      padding: const EdgeInsets.only(top: Space.s3),
                      child: Text('Saved on this till and sent to the server when it is back. The server checks it again — if it finds a different amount, a manager is asked to review it.'.tr, style: t.caption.copyWith(color: p.textSecondary)),
                    ),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.s4, Space.s2, Space.s4, Space.s4),
                  child: AppButton(key: const Key('orConfirm'), label: c.exchange ? 'Confirm exchange'.tr : 'Confirm return'.tr, icon: Icons.swap_horiz_rounded, loading: c.processing.value, onPressed: c.canConfirm ? () => c.confirm() : null),
                ),
              ]);
            }),
          ),
        ),
      ),
    );
  }

  static Widget _row(dynamic t, dynamic p, String l, String r, {Key? key}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(key: key, children: [Expanded(child: Text(l, style: (t.body as TextStyle).copyWith(color: p.textSecondary as Color))), Text(r, style: (t.subtitle as TextStyle).copyWith(color: p.textPrimary as Color))]),
      );
}

class _Find extends StatelessWidget {
  const _Find({required this.c});
  final OfflineReturnController c;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return ListView(padding: const EdgeInsets.all(Space.s4), children: [
      Text('Find the sale'.tr, style: t.title.copyWith(color: p.textPrimary)),
      const SizedBox(height: Space.s2),
      Text('Type the receipt number (R1-000123, OFF-…, INV-…) or scan the receipt. Works without the internet for sales made on this till in the last 30 days.'.tr, style: t.body.copyWith(color: p.textSecondary)),
      const SizedBox(height: Space.s3),
      AppTextField(key: const Key('orFind'), label: 'Receipt number'.tr, onSubmitted: c.find),
      const SizedBox(height: Space.s2),
      if (c.findMessage.value != null) Text(c.findMessage.value!, key: const Key('orFindMessage'), style: t.body.copyWith(color: p.danger)),
      for (final s in c.found)
        ListTile(key: Key('orFound_${s.key}'), title: Text(s.serverNumber ?? s.localNumber ?? s.key, style: t.body.copyWith(color: p.textPrimary)), subtitle: Text(s.customerName), onTap: () => c.pick(s)),
    ]);
  }
}

class _Done extends StatelessWidget {
  const _Done({required this.c});
  final OfflineReturnController c;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return ListView(padding: const EdgeInsets.all(Space.s4), children: [
      Icon(Icons.check_circle_rounded, color: p.success, size: 56),
      const SizedBox(height: Space.s2),
      Text(c.exchange ? 'Exchange saved'.tr : 'Return saved'.tr, key: const Key('orDone'), textAlign: TextAlign.center, style: t.title.copyWith(color: p.textPrimary)),
      Text('Number @a0. It will be sent to the server when the internet is back.'.trParams({'a0': '${c.doneNumber.value}'}), textAlign: TextAlign.center, style: t.body.copyWith(color: p.textSecondary)),
      const SizedBox(height: Space.s4),
      AppButton(key: const Key('orPrint'), label: 'Print receipt'.tr, icon: Icons.print_rounded, onPressed: c.printReceipt),
      if (c.printNote.value != null) Padding(padding: const EdgeInsets.only(top: Space.s2), child: Text(c.printNote.value!, textAlign: TextAlign.center, style: t.caption.copyWith(color: p.textSecondary))),
      const SizedBox(height: Space.s2),
      AppButton(key: const Key('orClose'), label: 'Done'.tr, variant: AppButtonVariant.secondary, onPressed: () => Get.back<void>()),
    ]);
  }
}

/// "Apples\n1.234 kg × 750.00/kg · 0.400 kg already returned" — a plain count for a piece line.
String _lineText(LedgerLine l, String Function(int) m) {
  final per = l.weighed ? '/kg' : '';
  final done = l.returnedQty > 0 ? '  ·  ${l.unitsText(l.returnedQty)} already returned' : '';
  return '${l.name}\n${l.unitsText(l.qty)} × ${m(l.unitMinor)}$per$done';
}
