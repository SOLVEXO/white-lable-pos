import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/money.dart';

/// L7 — the weight of a weighed item, typed by the cashier (kg or g). Returns grams, or null when cancelled. The price shown is what the line
/// will charge: unit price per kg × weight, rounded to the currency's minor unit.
class WeightSheet extends StatefulWidget {
  const WeightSheet({super.key, required this.product, required this.variant, this.initialGrams});
  final PosProductModel product;
  final PosProductVariant variant;
  final int? initialGrams;

  static Future<int?> open(PosProductModel product, PosProductVariant variant, {int? initialGrams}) =>
      AppBottomSheet.showGet<int>(WeightSheet(product: product, variant: variant, initialGrams: initialGrams), title: 'Weight'.tr);

  @override
  State<WeightSheet> createState() => _WeightSheetState();
}

class _WeightSheetState extends State<WeightSheet> {
  late final TextEditingController _kg = TextEditingController(text: widget.initialGrams == null ? '' : (widget.initialGrams! / 1000).toStringAsFixed(3));
  bool _grams = false;

  @override
  void dispose() {
    _kg.dispose();
    super.dispose();
  }

  int get _g {
    final v = double.tryParse(_kg.text.trim().replaceAll(',', '.')) ?? 0;
    return _grams ? v.round() : (v * 1000).round();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return StatefulBuilder(builder: (context, set) {
      final g = _g;
      final total = widget.variant.price * g / 1000;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('@a0 · @a1 per kg'.trParams({'a0': widget.product.name, 'a1': Money.format(widget.variant.price)}), style: t.subtitle.copyWith(color: p.textPrimary)),
          const SizedBox(height: Space.s3),
          Row(
            children: [
              Expanded(
                child: AppTextField(key: const Key('weightField'), label: _grams ? 'Weight (g)'.tr : 'Weight (kg)'.tr, controller: _kg, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => set(() {})),
              ),
              const SizedBox(width: Space.s2),
              ChoiceChip(key: const Key('weightUnit'), label: Text(_grams ? 'g' : 'kg'), selected: true, onSelected: (_) => set(() { _grams = !_grams; _kg.clear(); })),
            ],
          ),
          const SizedBox(height: Space.s2),
          Text(g > 0 ? '@a0 kg = @a1'.trParams({'a0': (g / 1000).toStringAsFixed(3), 'a1': Money.format(total)}) : 'Enter the weight.'.tr, key: const Key('weightTotal'), style: t.caption.copyWith(color: p.textSecondary)),
          const SizedBox(height: Space.s4),
          AppButton(key: const Key('weightAdd'), label: widget.initialGrams == null ? 'Add to sale'.tr : 'Save'.tr, icon: Icons.check_rounded, onPressed: g > 0 ? () => Get.back(result: g) : null),
        ],
      );
    });
  }
}
