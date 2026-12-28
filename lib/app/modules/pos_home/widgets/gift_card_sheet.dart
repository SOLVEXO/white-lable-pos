import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/local/idempotency_intent_store.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/pos_home_controller.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/money.dart';

/// L5 — gift cards at the till: check a balance, pay (part of) the sale with a card, sell / activate a card, top one up. Every step needs the
/// server (the balance lives there) and says so at once when the till is offline.
class GiftCardSheet extends StatefulWidget {
  const GiftCardSheet({super.key, required this.c});
  final PosHomeController c;

  static Future<void> open(PosHomeController c) => AppBottomSheet.showGet<void>(GiftCardSheet(c: c), title: 'Gift cards'.tr);

  @override
  State<GiftCardSheet> createState() => _GiftCardSheetState();
}

enum _Mode { balance, sell, topUp }

class _GiftCardSheetState extends State<GiftCardSheet> {
  final _code = TextEditingController();
  final _amount = TextEditingController();
  _Mode _mode = _Mode.balance;
  bool _busy = false;
  String _method = 'cash'; // FIX-10 / N8: how the customer paid for the card: only cash goes into the drawer's expected cash
  String? _error;
  String? _result;
  Map<String, dynamic>? _card;
  String _requestId = IdempotencyIntentStore.newKey(); // one per intended write, kept across a retry of the same tap

  @override
  void dispose() {
    _code.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _set(_Mode m) => setState(() {
        _mode = m;
        _error = null;
        _result = null;
        _card = null;
        _requestId = IdempotencyIntentStore.newKey();
      });

  Future<void> _check() async {
    setState(() { _busy = true; _error = null; _result = null; });
    final r = await widget.c.giftCardBalance(_code.text);
    if (!mounted) return;
    setState(() { _busy = false; _card = r.card; _error = r.error; });
  }

  Future<void> _write() async {
    final amount = double.tryParse(_amount.text.trim()) ?? 0;
    setState(() { _busy = true; _error = null; _result = null; });
    final r = await widget.c.giftCardWrite(amount: amount, code: _code.text, topUp: _mode == _Mode.topUp, requestId: _requestId, method: _method);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = r.error;
      if (r.card != null) {
        _card = r.card;
        _code.text = '${r.card!['code'] ?? _code.text}'; // keep the code in the field: the cashier reads it out / writes it on the card
        _result = '${_mode == _Mode.topUp ? 'Topped up' : 'Card ready'}: ${r.card!['code']} · balance ${Money.format((r.card!['balance'] as num?)?.toDouble() ?? 0)}';
        _requestId = IdempotencyIntentStore.newKey();
        _amount.clear();
      }
    });
  }

  Future<void> _pay() async {
    setState(() { _busy = true; _error = null; });
    final err = await widget.c.addGiftCard(_code.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err == null) {
      Get.back();
    } else {
      setState(() => _error = err);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final active = _card != null && '${_card!['status']}' == 'active';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: Space.s2,
          children: [
            ChoiceChip(key: const Key('giftModeBalance'), label: Text('Balance / pay'.tr), selected: _mode == _Mode.balance, onSelected: (_) => _set(_Mode.balance)),
            ChoiceChip(key: const Key('giftModeSell'), label: Text('Sell / activate'.tr), selected: _mode == _Mode.sell, onSelected: (_) => _set(_Mode.sell)),
            ChoiceChip(key: const Key('giftModeTopUp'), label: Text('Top up'.tr), selected: _mode == _Mode.topUp, onSelected: (_) => _set(_Mode.topUp)),
          ],
        ),
        const SizedBox(height: Space.s3),
        AppTextField(key: const Key('giftCode'), label: _mode == _Mode.sell ? 'Card code (leave empty for a new card)'.tr : 'Card code'.tr, controller: _code, enabled: !_busy, textInputAction: TextInputAction.next),
        if (_mode != _Mode.balance) ...[
          const SizedBox(height: Space.s2),
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s2),
            child: Wrap(
              spacing: Space.s2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Paid by'.tr, style: t.caption.copyWith(color: p.textSecondary)),
                for (final m in const ['cash', 'card', 'other'])
                  ChoiceChip(key: Key('giftPay_$m'), label: Text(PosPaymentMethod.label(m)), selected: _method == m, onSelected: _busy ? null : (_) => setState(() => _method = m)),
              ],
            ),
          ),
          AppTextField(key: const Key('giftAmount'), label: 'Amount'.tr, controller: _amount, enabled: !_busy, keyboardType: const TextInputType.numberWithOptions(decimal: true)),
        ],
        if (_error != null) Padding(padding: const EdgeInsets.only(top: Space.s2), child: Text(_error!, key: const Key('giftError'), style: t.caption.copyWith(color: p.dangerFg))),
        if (_result != null) Padding(padding: const EdgeInsets.only(top: Space.s2), child: Text(_result!, key: const Key('giftResult'), style: t.subtitle.copyWith(color: p.successFg))),
        if (_mode == _Mode.balance && _card != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.s2),
            child: Text('${_card!['code']} · ${_card!['status']} · balance ${Money.format((_card!['balance'] as num?)?.toDouble() ?? 0)}', key: const Key('giftBalance'), style: t.subtitle.copyWith(color: p.textPrimary)),
          ),
        const SizedBox(height: Space.s2),
        Text('Needs a connection — the balance is kept on the server.'.tr, style: t.caption.copyWith(color: p.textSecondary)),
        const SizedBox(height: Space.s4),
        if (_mode == _Mode.balance) ...[
          AppButton(key: const Key('giftCheck'), label: 'Check balance'.tr, icon: Icons.search_rounded, loading: _busy, onPressed: _busy ? null : _check),
          if (widget.c.hasItems) ...[
            const SizedBox(height: Space.s2),
            AppButton(key: const Key('giftPay'), label: 'Pay with this card'.tr, icon: Icons.card_giftcard_rounded, loading: _busy, onPressed: (_busy || (_card != null && !active)) ? null : _pay),
          ],
        ] else
          AppButton(key: const Key('giftSave'), label: _mode == _Mode.sell ? 'Sell / activate card'.tr : 'Top up card'.tr, icon: Icons.check_rounded, loading: _busy, onPressed: _busy ? null : _write),
      ],
    );
  }
}
