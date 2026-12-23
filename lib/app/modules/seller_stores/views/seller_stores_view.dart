import 'package:solvexo_pos/app/modules/seller_stores/controllers/seller_stores_controller.dart';
import 'package:solvexo_pos/app/modules/seller_stores/widgets/stores_hero_header.dart';
import 'package:solvexo_pos/app/modules/seller_stores/widgets/stores_list.dart';
import 'package:solvexo_pos/app/modules/seller_stores/widgets/stores_section_header.dart';
import 'package:solvexo_pos/app/modules/seller_stores/widgets/stores_shimmer.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class SellerStoresView extends StatelessWidget {
  SellerStoresView({super.key});

  final SellerStoresController controller = Get.put(SellerStoresController());

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.background,
      body: Obx(() {
        if (controller.isLoading.value) return const StoresShimmer();
        final err = controller.loadError.value;
        if (err != null) {
          return RefreshIndicator(
            onRefresh: controller.refreshStores,
            color: p.accent,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(Space.s6),
              children: [
                const SizedBox(height: Space.s12),
                Text(err, key: const Key('storesLoadError'), textAlign: TextAlign.center, style: context.type.body.copyWith(color: p.textSecondary)),
                const SizedBox(height: Space.s5),
                AppButton(label: 'Try again'.tr, onPressed: controller.refreshStores),
              ],
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: controller.refreshStores,
          color: p.accent,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: Column(
              children: [
                StoresHeroHeader(controller: controller),
                Transform.translate(
                  offset: const Offset(0, -Space.s6),
                  child: Container(
                    decoration: BoxDecoration(
                      color: p.background,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(Radii.xl),
                      ),
                    ),
                    child: Column(
                      children: [
                        const SizedBox(height: Space.s5),
                        StoresSectionHeader(controller: controller),
                        const SizedBox(height: Space.s3),
                        StoresList(controller: controller),
                        const SizedBox(height: Space.s4),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }
}
