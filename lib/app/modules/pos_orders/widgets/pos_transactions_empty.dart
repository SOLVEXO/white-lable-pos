import 'package:get/get.dart';
import 'package:flutter/material.dart';
import 'package:solvexo_pos/core/design/design.dart';

class PosTransactionsEmpty extends StatelessWidget {
  const PosTransactionsEmpty({super.key});

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.receipt_long_outlined,
      title: 'No transactions today'.tr,
      message: 'Completed sales will appear here'.tr,
    );
  }
}
