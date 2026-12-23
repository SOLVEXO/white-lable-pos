import 'package:get/get.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:flutter/material.dart';

class PosCloseShiftButton extends StatelessWidget {
  final VoidCallback onTap;

  const PosCloseShiftButton({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return AppButton(
      label: 'Close Shift & Log Out'.tr,
      variant: AppButtonVariant.danger,
      icon: Icons.logout_rounded,
      expand: true,
      onPressed: onTap,
    );
  }
}
