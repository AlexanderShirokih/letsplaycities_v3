import 'package:flutter/material.dart';
import 'package:lets_play_cities/base/game/game_variant.dart';
import 'package:lets_play_cities/i18n/strings.g.dart';
import 'package:lets_play_cities/screens/common/design/design.dart';

/// «Классика | Маршрут» with a hint about the picked variant, as in the Home
/// design. Without [routeEnabled] the Route segment is off and the hint says
/// [routeOffHint] instead.
class VariantSwitch extends StatelessWidget {
  final GameVariant selected;

  /// Called with the tapped variant; `null` turns the whole switch off
  final ValueChanged<GameVariant>? onChanged;

  final bool routeEnabled;

  /// The hint while [routeEnabled] is `false`
  final String? routeOffHint;

  const VariantSwitch({
    super.key,
    required this.selected,
    required this.onChanged,
    this.routeEnabled = true,
    this.routeOffHint,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final c = AppColors.of(context);
    final hint = !routeEnabled && routeOffHint != null
        ? routeOffHint!
        : selected == GameVariant.classic
        ? t.route.hintClassic
        : t.route.hintRoute;

    return Container(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [BoxShadow(color: c.edge, offset: const Offset(0, 3))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _variantButton(
                c,
                GameVariant.classic,
                AppGlyph.classic,
                t.route.variantClassic,
              ),
              const SizedBox(width: 6),
              _variantButton(
                c,
                GameVariant.route,
                AppGlyph.route,
                t.route.variantRoute,
                enabled: routeEnabled,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                hint,
                textAlign: TextAlign.center,
                style: AppText.bodyRegular.copyWith(
                  fontSize: 14,
                  height: 1.3,
                  color: c.inkSoft,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _variantButton(
    AppColors c,
    GameVariant value,
    AppGlyph glyph,
    String label, {
    bool enabled = true,
  }) {
    final isSelected = value == selected;
    final fg = isSelected ? Colors.white : c.inkSoft;
    final onTap = enabled ? onChanged : null;

    return Expanded(
      child: Semantics(
        button: true,
        selected: isSelected,
        enabled: onTap != null,
        inMutuallyExclusiveGroup: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap == null ? null : () => onTap(value),
          child: Opacity(
            opacity: enabled ? 1 : 0.4,
            child: Container(
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isSelected ? c.violet : null,
                borderRadius: BorderRadius.circular(14),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppIcon(glyph, size: 22, color: fg),
                    const SizedBox(width: 8),
                    Text(
                      label,
                      maxLines: 1,
                      style: AppText.section.copyWith(color: fg),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
