import 'package:lets_play_cities/base/game/game_variant.dart';

/// Describes information about remote server
class RemoteHost {
  /// IP address and port
  final String address;

  /// Server application string version
  final String versionName;

  /// Server application version build
  final int buildNumber;

  /// Device host name
  final String hostName;

  /// The rules of the games of the host; a host that does not tell plays
  /// the classic game
  final GameVariant variant;

  const RemoteHost({
    required this.address,
    required this.versionName,
    required this.buildNumber,
    required this.hostName,
    this.variant = GameVariant.classic,
  });
}
