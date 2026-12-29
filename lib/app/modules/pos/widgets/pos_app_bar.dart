import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/components/network_status_banner.dart' show kStatusPillClearance;
import 'package:solvexo_pos/app/components/store_brand_logo.dart';
import 'package:solvexo_pos/app/data/services/store_branding_service.dart';
import 'package:solvexo_pos/app/modules/pos/widgets/pos_lock_button.dart';
import 'package:solvexo_pos/config/app_brand.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// The header of the till's Products / Transactions / Settings screens: drawn on the page background (palette tokens
/// only, so it follows light and dark), a caption-sized subtitle over a headline title, and the cashier's initial.
class PosAppBar extends StatelessWidget {
  final String title;

  /// Defaults to the store's name (as its website shows it), or "Solvexo POS" before a store is known.
  final String? subtitle;

  const PosAppBar({super.key, this.title = 'Quick Sale', this.subtitle});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final b = StoreBrandingService.maybe;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Container(
        color: p.background,
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top + Space.s3 + kStatusPillClearance,
          left: Space.s5,
          right: Space.s5,
          bottom: Space.s2,
        ),
        child: Row(
          children: [
            const StoreBrandLogo(size: 36),
            const SizedBox(width: Space.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (subtitle != null || b == null)
                    Text(subtitle ?? '${AppBrand.appName} POS', style: t.caption.copyWith(color: p.textSecondary))
                  else
                    Obx(() => Text(b.storeId.value.isEmpty || b.storeName.value.isEmpty ? '${AppBrand.appName} POS' : b.storeName.value, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption.copyWith(color: p.textSecondary))),
                  const SizedBox(height: 2),
                  Semantics(
                    header: true,
                    child: Text(title, style: t.headline.copyWith(color: p.textPrimary)),
                  ),
                ],
              ),
            ),
            const PosLockButton(),
            FutureBuilder<String?>(
              future: AppPreferences.getPosEmployeeName(),
              builder: (context, snapshot) {
                final name = snapshot.data ?? '';
                final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : 'P';
                return Container(
                  width: Space.s10,
                  height: Space.s10,
                  decoration: BoxDecoration(color: p.accentFill, shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: Text(initial, style: t.subtitle.copyWith(color: p.onAccentFill, fontWeight: FontWeight.w700)),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
