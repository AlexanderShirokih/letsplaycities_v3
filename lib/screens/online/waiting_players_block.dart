import 'package:flutter/material.dart';
import 'package:lets_play_cities/base/game/game_variant.dart';
import 'package:lets_play_cities/i18n/strings.g.dart';
import 'package:lets_play_cities/remote/model/lps_user.dart';
import 'package:lets_play_cities/remote/protocol/game_messages.dart';
import 'package:lets_play_cities/screens/common/design/design.dart';
import 'package:lets_play_cities/screens/online/common_online_widgets.dart';

/// «Ждут игры»: the people who wait in the queues of other variants, with
/// «Играть» to join the game they wait for. Shows the first [shownRows] and
/// «Ещё N» that opens the rest.
class WaitingPlayersBlock extends StatefulWidget {
  /// How many players show before «Ещё N»
  static const shownRows = 2;

  final List<WaitingPlayer> players;

  /// The player pressed «Играть» for [player]
  final void Function(WaitingPlayer player) onPlay;

  const WaitingPlayersBlock({
    super.key,
    required this.players,
    required this.onPlay,
  });

  @override
  State<WaitingPlayersBlock> createState() => _WaitingPlayersBlockState();
}

class _WaitingPlayersBlockState extends State<WaitingPlayersBlock> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final players = widget.players;
    if (players.isEmpty) return const SizedBox.shrink();

    final t = context.t;
    final c = AppColors.of(context);
    final shown = _expanded
        ? players
        : players.take(WaitingPlayersBlock.shownRows).toList();
    final hidden = players.length - shown.length;

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  t.route.waitingTitle,
                  style: AppText.section.copyWith(fontSize: 16, color: c.ink),
                ),
              ),
              Text(
                '${players.length}',
                style: AppText.section.copyWith(fontSize: 16, color: c.inkSoft),
              ),
            ],
          ),
          const SizedBox(height: 6),
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < shown.length; i++) ...[
                  if (i > 0) Container(height: 2, color: c.bg),
                  _WaitingRow(player: shown[i], onPlay: widget.onPlay),
                ],
                if (hidden > 0) ...[
                  Container(height: 2, color: c.bg),
                  _MoreRow(
                    hidden: hidden,
                    onTap: () => setState(() => _expanded = true),
                  ),
                ],
              ],
            ),
          ),
          if (players.length == 1) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                t.route.waitingHint,
                textAlign: TextAlign.center,
                style: AppText.bodyRegular.copyWith(
                  fontSize: 14,
                  height: 1.3,
                  color: c.inkSoft,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _WaitingRow extends StatelessWidget {
  final WaitingPlayer player;
  final void Function(WaitingPlayer player) onPlay;

  const _WaitingRow({required this.player, required this.onPlay});

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final c = AppColors.of(context);

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 68),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              lpsUserAvatar(
                context,
                LpsUser(
                  id: player.id,
                  name: player.name,
                  avatarHash: player.avatarHash,
                  provider: '',
                  lastSeenAt: DateTime.fromMillisecondsSinceEpoch(0),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      player.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body.copyWith(fontSize: 15, color: c.ink),
                    ),
                    const SizedBox(height: 3),
                    VariantBadge(variant: player.variant),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Large text cuts the label rather than the name to nothing
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * _buttonShare,
                ),
                child: AppButton(
                  label: t.route.play,
                  kind: AppButtonKind.accent,
                  semanticLabel: t.route.playWith(name: player.name),
                  onPressed: () => onPlay(player),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The widest the button gets, as a part of the row
  static const _buttonShare = 0.4;
}

class _MoreRow extends StatelessWidget {
  final int hidden;
  final VoidCallback onTap;

  const _MoreRow({required this.hidden, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);

    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  context.t.route.moreWaiting(n: hidden),
                  style: AppText.body.copyWith(fontSize: 14, color: c.violet),
                ),
              ),
              Transform.rotate(
                angle: 1.5708,
                child: AppIcon(AppGlyph.chevron, size: 18, color: c.violet),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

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
