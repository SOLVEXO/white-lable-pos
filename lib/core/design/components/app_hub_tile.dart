import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../tokens/tokens.dart';
import 'app_card.dart';
import 'status_badge.dart';

/// A compact navigation tile for hub grids (More): a small tinted icon, a 1–2 line label that always fits (ellipsis only as a last resort),
/// an optional attention badge and a lock. Every tile in a [AppTileGrid] has the same height, so the grid never looks ragged.
/// The longer description stays available to screen readers through the semantic label.
class AppHubTile extends StatelessWidget {
  const AppHubTile({super.key, required this.icon, required this.title, this.description, this.onTap, this.badge = 0, this.locked = false, this.tone = StatusTone.accent});

  final IconData icon;
  final String title;
  final String? description;
  final VoidCallback? onTap;
  final int badge;
  final bool locked;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (bg, fg) = switch (tone) {
      StatusTone.success => (p.successSoft, p.successFg),
      StatusTone.warning => (p.warningSoft, p.warningFg),
      StatusTone.danger => (p.dangerSoft, p.dangerFg),
      StatusTone.info => (p.infoSoft, p.infoFg),
      StatusTone.accent => (p.accentSoft, p.accentFg),
      StatusTone.neutral => (p.fill, p.textSecondary),
    };
    return AppCard(
      padding: const EdgeInsets.all(Space.s3),
      onTap: onTap,
      semanticLabel: [title, ?description, if (locked) 'needs owner access', if (badge > 0) '$badge need attention'].join('. '),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: bg, borderRadius: Radii.rSm),
                child: Icon(icon, size: IconSizes.sm, color: fg),
              ),
              const Spacer(),
              if (badge > 0) StatusBadge('$badge', tone: StatusTone.warning),
              if (locked) Padding(padding: const EdgeInsetsDirectional.only(start: Space.s2), child: Icon(Icons.lock_outline_rounded, size: IconSizes.xs, color: p.textMuted)),
            ],
          ),
          const SizedBox(height: Space.s2),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, softWrap: true, style: context.type.label.copyWith(color: p.textPrimary, height: 1.25, letterSpacing: 0)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Equal-height tiles in a fixed-column grid: 2 columns on a phone, 3 from 600 dp. The height follows the text scale, so a large system font
/// grows every tile together instead of cutting the label.
class AppTileGrid extends StatelessWidget {
  const AppTileGrid({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final cols = w >= 900 ? 4 : (w >= 600 ? 3 : 2);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: cols,
      mainAxisSpacing: Space.s2,
      crossAxisSpacing: Space.s2,
      childAspectRatio: 1.9 / (scale < 1 ? 1 : scale),
      padding: EdgeInsets.zero,
      children: children,
    );
  }
}
