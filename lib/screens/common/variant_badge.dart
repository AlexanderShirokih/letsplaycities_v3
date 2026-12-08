import 'package:flutter/material.dart';
import 'package:lets_play_cities/base/game/game_variant.dart';
import 'package:lets_play_cities/i18n/strings.g.dart';
import 'package:lets_play_cities/screens/common/design/design.dart';

/// The glyph and the name of [variant] in a small line
class VariantBadge extends StatelessWidget {
  final GameVariant variant;

  const VariantBadge({super.key, required this.variant});

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final c = AppColors.of(context);
    final (glyph, label) = switch (variant) {
      GameVariant.classic => (AppGlyph.classic, t.route.variantClassic),
      GameVariant.route => (AppGlyph.route, t.route.variantRoute),
    };

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(glyph, size: 14, color: c.inkSoft),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.caption.copyWith(color: c.inkSoft),
          ),
        ),
      ],
    );
  }
}

/// «Режим: Маршрут» or «Режим: Классика» with the glyph of [variant]: the
/// rules a host plays
class VariantModeLine extends StatelessWidget {
  final GameVariant variant;

  /// The color of the glyph and the text; the secondary ink by default
  final Color? color;

  const VariantModeLine({super.key, required this.variant, this.color});

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final color = this.color ?? AppColors.of(context).inkSoft;
    final (glyph, label) = switch (variant) {
      GameVariant.classic => (AppGlyph.classic, t.route.variantClassic),
      GameVariant.route => (AppGlyph.route, t.route.variantRoute),
    };

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(glyph, size: 18, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            t.route.mode(mode: label),
            style: AppText.caption.copyWith(color: color, fontSize: 14),
          ),
        ),
      ],
    );
  }
}
