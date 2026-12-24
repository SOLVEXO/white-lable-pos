import 'package:flutter/material.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// The loading skeleton of the Sales list: the same compact shapes as the real card (never taller than the space it is given — it used to overflow).
class PosTransactionsShimmer extends StatelessWidget {
  const PosTransactionsShimmer({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: ListView.separated(
        padding: const EdgeInsets.all(Space.s4),
        itemCount: 6,
        physics: const NeverScrollableScrollPhysics(),
        separatorBuilder: (_, __) => const SizedBox(height: Space.s2),
        itemBuilder: (_, __) => const _ShimmerCard(),
      ),
    );
  }
}

class _ShimmerCard extends StatelessWidget {
  const _ShimmerCard();

  @override
  Widget build(BuildContext context) {
    return const AppCard(
      padding: EdgeInsets.symmetric(horizontal: Space.s3, vertical: Space.s2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [SkeletonBox(height: 14, width: 80), SkeletonBox(height: 14, width: 52)],
          ),
          SizedBox(height: Space.s2),
          Row(children: [SkeletonBox(height: 20, width: 50, radius: Radii.full), SizedBox(width: Space.s2), SkeletonBox(height: 12, width: 90)]),
          SizedBox(height: Space.s2),
          SkeletonBox(height: 10, width: 120),
        ],
      ),
    );
  }
}
