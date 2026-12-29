import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// One row of a hub list (Stock / More). Since G6.3 this is the design system's [AppListRow]; the name stays for the hubs.
class HubRow extends StatelessWidget {
  const HubRow({super.key, required this.icon, required this.title, this.subtitle, this.onTap, this.badge = 0, this.locked = false});

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final int badge;
  final bool locked;

  @override
  Widget build(BuildContext context) =>
      AppListRow(icon: icon, title: title.tr, subtitle: subtitle?.tr, onTap: onTap, badge: badge, locked: locked, chevron: true);
}

/// A hub tab root — the design system's [AppTabPage].
class HubScaffold extends StatelessWidget {
  const HubScaffold({super.key, required this.title, required this.children, this.listKey, this.trailing});

  /// Top-right of the header (the Lock button on the Stock / More tabs).
  final Widget? trailing;
  final String title;
  final List<Widget> children;
  final Key? listKey;

  @override
  Widget build(BuildContext context) => AppTabPage(title: title, listKey: listKey, trailing: trailing, children: children);
}

/// A titled group of hub rows — the design system's [AppSection].
class HubSection extends StatelessWidget {
  const HubSection(this.title, this.rows, {super.key, this.grid = false});
  final String title;
  final List<Widget> rows;

  /// Draw the rows as an equal-height tile grid (the More tab) instead of a list.
  final bool grid;

  @override
  Widget build(BuildContext context) {
    if (!grid || rows.isEmpty) return AppSection(title.tr, rows);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(title.tr),
          AppTileGrid(children: [
            for (final r in rows)
              if (r is HubRow) AppHubTile(icon: r.icon, title: r.title.tr, description: r.subtitle?.tr, onTap: r.onTap, badge: r.badge, locked: r.locked) else r,
          ]),
        ],
      ),
    );
  }
}
