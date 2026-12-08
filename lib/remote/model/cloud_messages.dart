import 'package:equatable/equatable.dart';
import 'package:lets_play_cities/base/game/game_variant.dart';
import 'package:meta/meta.dart';

@sealed
class IncomingCloudMessage {
  const IncomingCloudMessage();
}

/// Invitation to a game, the push `{type: "invite", fromId, fromName}` and,
/// for a game of Route, `variant: "route"`. The push does not say who it is
/// for: the account that is signed in answers it.
class GameRequest extends IncomingCloudMessage with Equatable {
  /// The `type` of the push data
  static const pushType = 'invite';

  /// ID of the user who invites
  final int fromId;

  /// Name of the user who invites
  final String fromName;

  /// The rules of the game; the classic game when the push names none
  final GameVariant variant;

  const GameRequest(
    this.fromId,
    this.fromName, {
    this.variant = GameVariant.classic,
  });

  /// Reads [data] of a push; `null` unless it is a well-formed invitation.
  /// FCM delivers every value as a string.
  static GameRequest? tryParse(Map<String, dynamic> data) {
    if (data['type'] != pushType) return null;

    final fromId = int.tryParse('${data['fromId']}');
    final fromName = data['fromName'];
    if (fromId == null || fromName is! String) return null;

    // The server names the variant of Route only: anything else is classic
    final variant = data['variant'] == GameVariant.route.name
        ? GameVariant.route
        : GameVariant.classic;

    return GameRequest(fromId, fromName, variant: variant);
  }

  @override
  bool get stringify => true;

  @override
  List<Object?> get props => [fromId, fromName, variant];
}
