import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/modules/pos/views/pos_hub_widgets.dart';
import 'package:solvexo_pos/app/modules/pos_catalog_admin/views/bulk_barcode_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_reports/views/report_widgets.dart';
import 'package:solvexo_pos/app/routes/app_pages.dart';

/// G4.5 products & pricing: the entry to the catalog-admin screens. Managers by default (the permission matrix); the server refuses the rest
/// and each screen says so.
class CatalogAdminHubView extends StatelessWidget {
  const CatalogAdminHubView({super.key});

  @override
  Widget build(BuildContext context) => HubScaffold(
    title: 'Products & pricing'.tr,
    listKey: const Key('catalogHub'),
    children: [
      const ReportInfo('Changes here need an internet connection and apply on every till.'),
      HubSection('Products', [
        HubRow(
          key: const Key('hubNewProduct'),
          icon: Icons.add_box_outlined,
          title: 'New product'.tr,
          subtitle: 'Name, category, variants, prices and starting stock'.tr,
          onTap: () => Get.toNamed(Routes.posCatalogNewProduct),
        ),
        HubRow(key: const Key('hubCategories'), icon: Icons.category_outlined, title: 'Categories'.tr, subtitle: 'Add, rename and delete'.tr, onTap: () => Get.toNamed(Routes.posCatalogCategories)),
        if (ServerCapabilities.has('barcodeGenerate'))
          HubRow(
            key: const Key('hubBulkBarcodes'),
            icon: Icons.qr_code_2_rounded,
            title: 'Generate missing barcodes'.tr,
            subtitle: 'Give every item without a barcode its own EAN-13'.tr,
            onTap: () => showBulkBarcodeSheet(context),
          ),
        HubRow(
          key: const Key('hubImport'),
          icon: Icons.upload_file_rounded,
          title: 'Import from CSV'.tr,
          subtitle: 'Products or categories, same columns as the dashboard'.tr,
          onTap: () => Get.toNamed(Routes.posCatalogImport),
        ),
      ]),
      HubSection('Pricing', [
        HubRow(
          key: const Key('hubModifiers'),
          icon: Icons.tune_rounded,
          title: 'Modifier groups'.tr,
          subtitle: 'Options sold with a product, like size or extras'.tr,
          onTap: () => Get.toNamed(Routes.posModifierGroups),
        ),
        HubRow(
          key: const Key('hubPriceBooks'),
          icon: Icons.sell_outlined,
          title: 'Price books'.tr,
          subtitle: 'Other prices for some items, for a time or a customer'.tr,
          onTap: () => Get.toNamed(Routes.posPriceBooks),
        ),
      ]),
    ],
  );
}
