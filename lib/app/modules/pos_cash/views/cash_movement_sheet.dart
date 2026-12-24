import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';
import 'package:solvexo_pos/app/components/app_image_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_cash_models.dart';
import 'package:solvexo_pos/app/modules/pos_cash/controllers/cash_common.dart';
import 'package:solvexo_pos/app/modules/pos_cash/controllers/cash_movement_controller.dart';
import 'package:solvexo_pos/app/modules/pos_cash/views/cash_widgets.dart';
import 'package:solvexo_pos/app/modules/pos_supply/views/supply_widgets.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// Cash in / cash out on the open shift: a reason (category chips), the amount, a note (required for "other"). Works offline: it is saved on this device
/// and sent when the till is online. Closes with the [CashOutcome] (booked now, or queued).
class CashMovementSheet extends StatefulWidget {
  const CashMovementSheet({super.key, required this.controller});
  final CashMovementController controller;

  static Future<CashOutcome?> open({String type = 'cash_in', CashMovementController? controller}) => AppBottomSheet.showGet<CashOutcome>(
    CashMovementSheet(controller: controller ?? CashMovementController(initialType: type)),
    title: 'Cash in / out'.tr,
  );

  @override
  State<CashMovementSheet> createState() => _CashMovementSheetState();
}

class _CashMovementSheetState extends State<CashMovementSheet> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  CashMovementController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.start();
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (await c.submit() && mounted) {
      final notice = c.photoNotice.value;
      Get.back<CashOutcome>(result: c.outcome.value);
      if (notice != null) CustomAppSnackbar.warning(notice);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (c.queue != null)
          Obx(() {
            final n = c.hasOpenShift ? c.queue!.waitingForSession(c.sessionId.value!).length : 0;
            return n == 0
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: Space.s3),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: WaitingToSyncBadge(count: n),
                    ),
                  );
          }),
        Obx(
          () => Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  key: const Key('cmIn'),
                  label: Center(child: Text('Cash in'.tr)),
                  selected: c.isIn,
                  onSelected: (_) => c.setType('cash_in'),
                ),
              ),
              const SizedBox(width: Space.s2),
              Expanded(
                child: ChoiceChip(
                  key: const Key('cmOut'),
                  label: Center(child: Text('Cash out'.tr)),
                  selected: !c.isIn,
                  onSelected: (_) => c.setType('cash_out'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.s3),
        Text('Reason'.tr, style: t.caption.copyWith(color: p.textSecondary)),
        const SizedBox(height: Space.s1),
        Obx(
          () => Wrap(
            spacing: Space.s2,
            runSpacing: Space.s1,
            children: [
              for (final cat in c.categories) ChoiceChip(key: Key('cmCat_$cat'), label: Text(cashCategoryLabel(cat)), selected: c.category.value == cat, onSelected: (_) => c.pickCategory(cat)),
            ],
          ),
        ),
        const SizedBox(height: Space.s3),
        Obx(
          () => AppTextField(
            key: const Key('cmAmount'),
            label: c.cur == null ? 'Amount'.tr : 'Amount (${c.cur!.code})',
            controller: _amount,
            mono: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            onChanged: (s) => c.amountText.value = s,
          ),
        ),
        const SizedBox(height: Space.s3),
        Obx(() => AppTextField(key: const Key('cmNote'), label: c.noteRequired ? 'Note (required)'.tr : 'Note (optional)'.tr, controller: _note, onChanged: (s) => c.note.value = s)),
        Obx(
          () => c.hasOpenShift || c.loadingConfig.value
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: Space.s3),
                  child: Text(
                    'Open a shift to record cash in or out.'.tr,
                    key: const Key('cmNoShift'),
                    style: t.caption.copyWith(color: p.warningFg),
                  ),
                ),
        ),
        Obx(
          () => !c.loadingConfig.value && c.cur == null
              ? Padding(
                  padding: const EdgeInsets.only(top: Space.s3),
                  child: Text(
                    'Connect once so the till can learn the store currency.'.tr,
                    key: const Key('cmNoCurrency'),
                    style: t.caption.copyWith(color: p.warningFg),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        Obx(() => SupplyErrorText(c.error.value, errorKey: const Key('cmError'))),
        Obx(
          () => cashOnlineRx().value
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: Space.s3),
                  child: Text(
                    'Offline. This will be saved on this device and sent when the till is online.'.tr,
                    key: const Key('cmOffline'),
                    style: t.caption.copyWith(color: p.textSecondary),
                  ),
                ),
        ),
        const SizedBox(height: Space.s3),
        // G5.1: a photo of the slip (optional; uploaded when the movement is recorded online)
        Obx(
          () => AppButton(
            key: const Key('cmPhoto'),
            label: c.photo.value == null ? 'Add a photo of the slip'.tr : 'Photo added — change'.tr,
            icon: c.photo.value == null ? Icons.add_a_photo_outlined : Icons.check_circle_outline_rounded,
            variant: AppButtonVariant.ghost,
            onPressed: () => AppImagePicker.show(onPicked: c.setPhoto, title: 'Slip photo'.tr, canRemove: c.photo.value != null, onRemove: () => c.setPhoto(null)),
          ),
        ),
        const SizedBox(height: Space.s2),
        Obx(() => AppButton(key: const Key('cmConfirm'), label: cashOnlineRx().value ? 'Record'.tr : 'Save on this device'.tr, loading: c.busy.value, onPressed: c.canSubmit ? _save : null)),
        const SizedBox(height: Space.s2),
      ],
    );
  }
}
