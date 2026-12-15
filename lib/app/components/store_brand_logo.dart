import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/store_branding_service.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// Up to two initials of a store name ("Corner Bakery" → "CB", "Kiosk" → "K"; nothing usable → "S").
String storeInitials(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (parts.length >= 2) return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  return parts.isNotEmpty ? parts[0][0].toUpperCase() : 'S';
}

/// The signed-in store's logo tile, same size and rounded shape as [BrandLogo]. Fallback order:
/// 1. the store's website logo (cached on the device, so it shows offline and on a cold start),
/// 2. the store's initials tile (store known, no logo),
/// 3. the Solvexo [BrandLogo] (no store known yet, e.g. the pre-login screen) — or nothing when [solvexoFallback] is false
///    (the splash cross-fades this layer in over the Solvexo tile).
class StoreBrandLogo extends StatelessWidget {
  const StoreBrandLogo({
    super.key,
    this.size = 120,
    this.solvexoFallback = true,
    this.service,
  });
  final double size;
  final bool solvexoFallback;

  /// For tests; defaults to the registered [StoreBrandingService].
  final StoreBrandingService? service;

  @override
  Widget build(BuildContext context) {
    final s = service ?? StoreBrandingService.maybe;
    if (s == null) {
      return solvexoFallback ? BrandLogo(size: size) : const SizedBox.shrink();
    }
    return Obx(() {
      if (s.storeId.value.isEmpty) {
        return solvexoFallback ? BrandLogo(size: size) : const SizedBox.shrink();
      }
      final name = s.storeName.value;
      final label = name.isEmpty ? 'Store logo' : name;
      final bytes = s.logoBytes.value;
      final radius = BorderRadius.circular(size * 0.22);
      final p = context.palette;
      final initials = _Initials(size: size, name: name, radius: radius);
      return Semantics(
        label: label,
        image: true,
        child: SizedBox(
          width: size,
          height: size,
          child: bytes == null
              ? initials
              : ClipRRect(
                  borderRadius: radius,
                  child: ColoredBox(
                    color: p.surface,
                    child: Padding(
                      padding: EdgeInsets.all(size * 0.08),
                      child: Image.memory(
                        bytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.medium,
                        cacheWidth:
                            (size * MediaQuery.devicePixelRatioOf(context))
                                .round(),
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => initials,
                      ),
                    ),
                  ),
                ),
        ),
      );
    });
  }
}

class _Initials extends StatelessWidget {
  const _Initials({
    required this.size,
    required this.name,
    required this.radius,
  });
  final double size;
  final String name;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: p.accentFill, borderRadius: radius),
      child: ExcludeSemantics(
        child: Padding(
          padding: EdgeInsets.all(size * 0.18),
          child: FittedBox(
            child: Text(
              storeInitials(name),
              style: context.type.headline.copyWith(
                color: p.onAccentFill,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
