import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_product_model.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// Opens a product's stock detail (levels, movements, labels, adjust for people allowed to). One variant → straight in; several → pick one.
/// Reading is open to anyone signed in; only the adjust button inside is owner-gated.
Future<void> openProductStockDetail(PosProductModel product) async {
  final vs = product.variants;
  if (vs.isEmpty) return;
  if (vs.length == 1) {
    await Get.toNamed<void>(
      Routes.posStockDetail,
      arguments: {'variantId': vs.first.variantId},
    );
    return;
  }
  await AppBottomSheet.showGet<void>(
    Builder(
      builder: (context) {
        final p = context.palette;
        final t = context.type;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final v in vs)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s2),
                child: AppCard(
                  radius: Radii.rMd,
                  onTap: () {
                    Get.back<void>();
                    Get.toNamed<void>(
                      Routes.posStockDetail,
                      arguments: {'variantId': v.variantId},
                    );
                  },
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          v.sku,
                          style: t.body.copyWith(color: p.textPrimary),
                        ),
                      ),
                      Text(
                        '@a0 in stock'.trParams({'a0': '${v.stock}'}),
                        style: t.caption.copyWith(color: p.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    ),
    title: product.name,
  );
}
