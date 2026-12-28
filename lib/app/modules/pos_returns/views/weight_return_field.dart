import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/weight_sheet.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// FIX-2: how much of a WEIGHED line comes back — kilograms typed in (up to 3 decimals), or the whole remaining weight. [units] are grams.
class WeightReturnField extends StatefulWidget {
  const WeightReturnField({super.key, required this.id, required this.maxGrams, required this.grams, required this.onGrams, this.idPrefix = 'returnWeight'});
  final String id;
  final int maxGrams;
  final int grams;
  final ValueChanged<int> onGrams;
  final String idPrefix;

  @override
  State<WeightReturnField> createState() => _WeightReturnFieldState();
}

class _WeightReturnFieldState extends State<WeightReturnField> {
  late final TextEditingController _c = TextEditingController(text: _fmt(widget.grams));

  static String _fmt(int g) => g <= 0 ? '' : (g / 1000).toStringAsFixed(3);

  @override
  void didUpdateWidget(covariant WeightReturnField old) {
    super.didUpdateWidget(old);
    // a scanned label / "whole line" changes the value from outside
    final typed = ((double.tryParse(_c.text) ?? 0) * 1000).round();
    if (typed != widget.grams) _c.text = _fmt(widget.grams);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.id;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 170, // FIX-10: 120 clipped the label ("Ret…") and pushed the kg suffix out of line
          child: AppTextField(
            key: Key('${widget.idPrefix}_$id'),
            label: 'Return weight'.tr,
            controller: _c,
            suffix: Text('kg'.tr),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,4}([.,]\d{0,3})?'))],
            onChanged: (v) => widget.onGrams(((double.tryParse(v.replaceAll(',', '.')) ?? 0) * 1000).round()),
          ),
        ),
        const SizedBox(width: Space.s2),
        TextButton(key: Key('${widget.idPrefix}All_$id'), onPressed: () => widget.onGrams(widget.maxGrams), child: Text('All'.tr)),
        IconButton(
          key: Key('${widget.idPrefix}Sheet_$id'),
          tooltip: 'Weight'.tr,
          icon: const Icon(Icons.scale_rounded),
          onPressed: () async {
            final g = await WeightSheet.openForReturn(heading: 'Up to @a0'.trParams({'a0': weightText(widget.maxGrams)}), maxGrams: widget.maxGrams, initialGrams: widget.grams > 0 ? widget.grams : null);
            if (g != null) widget.onGrams(g);
          },
        ),
      ],
    );
  }
}

String weightText(int grams) => '${(grams / 1000).toStringAsFixed(3)} kg';

/// "Sold 1.234 kg · returned 0.400 kg" for a weighed line.
String weighedSoldText(PosSaleItemModel i) {
  final sold = 'Sold @a0'.trParams({'a0': weightText(i.soldUnits)});
  if (i.refundedUnits <= 0) return sold;
  final back = 'returned @a0'.trParams({'a0': weightText(i.refundedUnits)});
  return '$sold · $back';
}
