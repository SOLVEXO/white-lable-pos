import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/services/price_freshness.dart';
import 'package:solvexo_pos/app/l10n/app_locale.dart';
import 'package:solvexo_pos/app/data/services/theme_preference.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// Settings → Appearance (G6.4): System / Light / Dark for THIS device. Every role sees it (a device preference, not a store setting);
/// the choice applies at once and is kept across restarts and sign-out.
class AppearanceSection extends StatelessWidget {
  const AppearanceSection({super.key, this.preference});
  final ThemePreference? preference;

  ThemePreference? get _pref => preference ?? (Get.isRegistered<ThemePreference>() ? Get.find<ThemePreference>() : null);

  @override
  Widget build(BuildContext context) {
    final pref = _pref;
    if (pref == null) return const SizedBox.shrink();
    return Obx(() {
      final c = pref.choice.value;
      return AppSection('Appearance', [
        AppListRow(
          key: const Key('settingsAppearance'),
          icon: switch (c) { AppearanceChoice.system => Icons.brightness_auto_rounded, AppearanceChoice.light => Icons.light_mode_outlined, AppearanceChoice.dark => Icons.dark_mode_outlined },
          title: 'Appearance'.tr,
          subtitle: 'This device only'.tr,
          trailing: Text(c.label.tr, style: context.type.bodySmall.copyWith(color: context.palette.textSecondary)),
          onTap: () => showAppearanceSheet(context, pref),
        ),
      ]);
    });
  }
}

/// The three choices as rows with a check on the current one; picking one applies it immediately and closes the sheet.
Future<void> showAppearanceSheet(BuildContext context, ThemePreference pref) => AppBottomSheet.show<void>(
      context,
      title: 'Appearance'.tr,
      builder: (ctx) => Obx(() {
        final current = pref.choice.value;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final c in AppearanceChoice.values) ...[
              AppListRow(
                key: Key('appearance_${c.name}'),
                icon: switch (c) { AppearanceChoice.system => Icons.brightness_auto_rounded, AppearanceChoice.light => Icons.light_mode_outlined, AppearanceChoice.dark => Icons.dark_mode_outlined },
                title: c.label.tr,
                subtitle: c.description.tr,
                tone: c == current ? StatusTone.accent : StatusTone.neutral,
                chevron: false,
                trailing: c == current ? Icon(Icons.check_rounded, color: ctx.palette.accentFg) : null,
                onTap: () async {
                  await pref.set(c);
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
              ),
              const SizedBox(height: Space.s2),
            ],
          ],
        );
      }),
    );


/// Settings → "Price freshness" (L1.1): after how long the sale screen's "Prices updated … ago" turns amber. This device only.
class PriceFreshnessSection extends StatelessWidget {
  const PriceFreshnessSection({super.key});
  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final h = PriceFreshness.staleHours.value;
      return AppSection('Prices', [
        AppListRow(
          key: const Key('settingsPriceFreshness'),
          icon: Icons.update_rounded,
          title: 'Warn when prices are old'.tr,
          subtitle: 'The sale screen shows when prices were last updated and turns amber after this long. This device only.'.tr,
          trailing: Text(PriceFreshness.hoursLabel(h), style: context.type.bodySmall.copyWith(color: context.palette.textSecondary)),
          onTap: () => AppBottomSheet.show<void>(
            context,
            title: 'Warn when prices are older than'.tr,
            builder: (ctx) => Obx(
              () => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final c in PriceFreshness.choices) ...[
                    AppListRow(
                      key: Key('priceFresh_$c'),
                      icon: Icons.schedule_rounded,
                      title: PriceFreshness.hoursLabel(c),
                      tone: c == PriceFreshness.staleHours.value ? StatusTone.accent : StatusTone.neutral,
                      chevron: false,
                      trailing: c == PriceFreshness.staleHours.value ? Icon(Icons.check_rounded, color: ctx.palette.accentFg) : null,
                      onTap: () async {
                        await PriceFreshness.set(c);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
                    ),
                    const SizedBox(height: Space.s2),
                  ],
                ],
              ),
            ),
          ),
        ),
      ]);
    });
  }
}


/// Settings → Language (L10): English / اردو (right-to-left) and, with Urdu, the digit style (0-9 by default, ۰-۹ optional). This device only.
class LanguageSection extends StatelessWidget {
  const LanguageSection({super.key});
  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<AppLocalePreference>()) return const SizedBox.shrink();
    final pref = Get.find<AppLocalePreference>();
    return Obx(() {
      final l = pref.language.value;
      return AppSection('Language', [
        AppListRow(
          key: const Key('settingsLanguage'),
          icon: Icons.translate_rounded,
          title: 'Language'.tr,
          subtitle: 'This device only'.tr,
          trailing: Text(l.nativeName, style: context.type.bodySmall.copyWith(color: context.palette.textSecondary)),
          onTap: () => AppBottomSheet.show<void>(
            context,
            title: 'Language'.tr,
            builder: (ctx) => Obx(
              () => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final c in AppLanguage.values) ...[
                    AppListRow(
                      key: Key('language_${c.name}'),
                      icon: Icons.language_rounded,
                      title: c.nativeName,
                      subtitle: c.label.tr,
                      tone: c == pref.language.value ? StatusTone.accent : StatusTone.neutral,
                      chevron: false,
                      trailing: c == pref.language.value ? Icon(Icons.check_rounded, color: ctx.palette.accentFg) : null,
                      onTap: () async {
                        await pref.setLanguage(c);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
                    ),
                    const SizedBox(height: Space.s2),
                  ],
                  if (pref.language.value == AppLanguage.ur)
                    AppListRow(
                      key: const Key('languageDigits'),
                      icon: Icons.pin_outlined,
                      title: 'Urdu digits (۰۱۲۳)'.tr,
                      subtitle: 'Off = 0123 (default)'.tr,
                      chevron: false,
                      trailing: Icon(pref.easternDigits.value ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, color: ctx.palette.accentFg),
                      onTap: () => pref.setEasternDigits(!pref.easternDigits.value),
                    ),
                ],
              ),
            ),
          ),
        ),
      ]);
    });
  }
}
