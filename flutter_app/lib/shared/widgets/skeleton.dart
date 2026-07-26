import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import '../../core/theme/app_colors.dart';

/// Shimmering placeholder primitives for loading states.
///
/// Prefer these over a bare [CircularProgressIndicator] for content that has a
/// known shape (lists, cards, stat rows): a skeleton that mirrors the final
/// layout makes the app feel dramatically faster on slow connections, even
/// though the load time is identical.
///
/// Matches the shimmer look established in the home screen:
/// base = surfaceVariant, highlight = white.
class Skeleton {
  const Skeleton._();

  /// Wraps [child] in the app's standard shimmer sweep so every opaque block
  /// inside it animates in sync.
  static Widget shimmer({required Widget child}) => Shimmer.fromColors(
        baseColor: AppColors.surfaceVariant,
        highlightColor: Colors.white,
        child: child,
      );
}

/// A single rounded placeholder block (a "bar" of text, an avatar, a chip…).
/// Must live inside a [Skeleton.shimmer] (or a prebuilt skeleton below) to
/// animate.
class SkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;

  const SkeletonBox({
    super.key,
    this.width,
    this.height = 14,
    this.radius = 8,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// A card-shaped list row placeholder: a leading square + two text bars.
/// Mirrors the common "icon + title + subtitle" list item across the app.
class SkeletonCard extends StatelessWidget {
  final double height;

  const SkeletonCard({super.key, this.height = 76});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: const Row(
        children: [
          SkeletonBox(width: 44, height: 44, radius: 12),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(height: 13, width: 180),
                SizedBox(height: 8),
                SkeletonBox(height: 10, width: 110),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A vertical run of [SkeletonCard]s, shimmering together — the drop-in
/// replacement for a full-screen spinner on a list. Use inside a normal box
/// layout (Column / ListView); for a [CustomScrollView] wrap it in a
/// [SliverToBoxAdapter] or use [SliverSkeletonList].
class SkeletonList extends StatelessWidget {
  final int count;
  final double itemHeight;
  final double gap;
  final EdgeInsetsGeometry padding;

  const SkeletonList({
    super.key,
    this.count = 6,
    this.itemHeight = 76,
    this.gap = 12,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
  });

  @override
  Widget build(BuildContext context) {
    return Skeleton.shimmer(
      child: Padding(
        padding: padding,
        child: Column(
          children: [
            for (var i = 0; i < count; i++) ...[
              SkeletonCard(height: itemHeight),
              if (i != count - 1) SizedBox(height: gap),
            ],
          ],
        ),
      ),
    );
  }
}

/// Sliver form of [SkeletonList] for use directly inside a [CustomScrollView].
class SliverSkeletonList extends StatelessWidget {
  final int count;
  final double itemHeight;
  final double gap;
  final EdgeInsetsGeometry padding;

  const SliverSkeletonList({
    super.key,
    this.count = 6,
    this.itemHeight = 76,
    this.gap = 12,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
  });

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: SkeletonList(
        count: count,
        itemHeight: itemHeight,
        gap: gap,
        padding: padding,
      ),
    );
  }
}
