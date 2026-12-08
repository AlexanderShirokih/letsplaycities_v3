import 'dart:convert';

import 'package:lets_play_cities/base/game/game_variant.dart';
import 'package:lets_play_cities/remote/model/lps_user.dart';
import 'package:lets_play_cities/remote/model/social.dart';
import 'package:lets_play_cities/remote/protocol/game_messages.dart';

/// Converts the messages of `WS /v1/game` to and from JSON text. Both sides
/// are here: the client uses the server decoder and the client encoder, the
/// LAN host the other two. Every decoder throws [FormatException] for text
/// that is not a message of its side.
class GameMessageCodec {
  const GameMessageCodec();

  String encodeClient(ClientGameMessage message) =>
      jsonEncode(_clientToJson(message));

  ClientGameMessage decodeClient(String text) => _decode(text, _clientFromJson);

  String encodeServer(ServerGameMessage message) =>
      jsonEncode(_serverToJson(message));

  ServerGameMessage decodeServer(String text) => _decode(text, _serverFromJson);

  T _decode<T>(String text, T Function(String, Map<String, dynamic>) read) {
    final Object? json = jsonDecode(text);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('A message must be a JSON object');
    }

    final type = json['type'];
    if (type is! String) {
      throw const FormatException('A message has no "type"');
    }

    try {
      return read(type, json);
    } on TypeError catch (e) {
      throw FormatException('Malformed "$type" message: $e');
    }
  }

  Map<String, Object?> _clientToJson(ClientGameMessage message) =>
      switch (message) {
        Hello() => {
          'type': 'hello',
          'protocol': message.protocol,
          'client': message.client,
          'name': message.name,
          if (message.features.isNotEmpty) 'features': message.features,
        },
        Find() => {'type': 'find', ..._variantJson(message.variant)},
        Invite() => {
          'type': 'invite',
          'userId': message.userId,
          ..._variantJson(message.variant),
        },
        InviteReply() => {
          'type': 'inviteReply',
          'userId': message.userId,
          'accept': message.accept,
        },
        Cancel() => {'type': 'cancel'},
        WordMsg() => {'type': 'word', 'text': message.text},
        ChatMsg() => {'type': 'chat', 'text': message.text},
        Leave() => {'type': 'leave'},
      };

  ClientGameMessage _clientFromJson(String type, Map<String, dynamic> json) =>
      switch (type) {
        'hello' => Hello(
          protocol: json['protocol'] as int,
          client: json['client'] as String,
          name: json['name'] as String? ?? '',
          features: _featuresFromJson(json),
        ),
        'find' => Find(
          variant: GameVariant.fromWire(json['variant'] as String?),
        ),
        'invite' => Invite(
          json['userId'] as int,
          variant: GameVariant.fromWire(json['variant'] as String?),
        ),
        'inviteReply' => InviteReply(
          json['userId'] as int,
          accept: json['accept'] as bool,
        ),
        'cancel' => const Cancel(),
        'word' => WordMsg(json['text'] as String),
        'chat' => ChatMsg(json['text'] as String),
        'leave' => const Leave(),
        _ => throw FormatException('Unknown client message "$type"'),
      };

  Map<String, Object?> _serverToJson(ServerGameMessage message) =>
      switch (message) {
        Welcome() => {
          'type': 'welcome',
          'user': message.user.toJson(),
          if (message.features.isNotEmpty) 'features': message.features,
        },
        Waiting() => {
          'type': 'waiting',
          'players': [
            for (final player in message.players)
              {
                'id': player.id,
                'name': player.name,
                'avatarHash': player.avatarHash,
                'variant': player.variant.name,
              },
          ],
        },
        SkipMsg() => {'type': 'skip', 'by': message.by},
        Queued() => {'type': 'queued'},
        InviteStatus() => {
          'type': 'inviteStatus',
          'userId': message.userId,
          'status': message.status.name,
        },
        Match() => {
          'type': 'match',
          'gameId': message.gameId,
          'opponent': {
            'id': message.opponent.id,
            'name': message.opponent.name,
            'avatarHash': message.opponent.avatarHash,
            'friendship': message.opponent.friendship.name,
          },
          'youStart': message.youStart,
          'moveTimeSec': message.moveTimeSec,
          if (message.variant != GameVariant.classic)
            'variant': message.variant.name,
          if (message.movesPerPlayer != null)
            'movesPerPlayer': message.movesPerPlayer,
        },
        WordResultMsg() => {
          'type': 'word',
          'by': message.by,
          'text': message.text,
          'status': message.status.name,
          if (message.km != null) 'km': message.km,
        },
        ChatIn() => {'type': 'chat', 'by': message.by, 'text': message.text},
        GameOver() => {
          'type': 'gameOver',
          'reason': message.reason.name,
          'loser': message.loser,
          'words': message.words,
          'durationSec': message.durationSec,
          if (message.km != null)
            'km': {
              for (final entry in message.km!.entries)
                '${entry.key}': entry.value,
            },
        },
        ProtocolError() => {'type': 'error', 'code': message.code},
      };

  ServerGameMessage _serverFromJson(String type, Map<String, dynamic> json) =>
      switch (type) {
        'welcome' => Welcome(
          LpsUser.fromJson(json['user'] as Map<String, dynamic>),
          features: _featuresFromJson(json),
        ),
        'waiting' => Waiting([
          for (final player in json['players'] as List<dynamic>)
            _waitingPlayerFromJson(player as Map<String, dynamic>),
        ]),
        'skip' => SkipMsg(json['by'] as int),
        'queued' => const Queued(),
        'inviteStatus' => InviteStatus(
          json['userId'] as int,
          InviteStatusKind.fromWire(json['status'] as String),
        ),
        'match' => _matchFromJson(json),
        'word' => WordResultMsg(
          json['by'] as int,
          json['text'] as String,
          WordStatus.fromWire(json['status'] as String),
          km: json['km'] as int?,
        ),
        'chat' => ChatIn(json['by'] as int, json['text'] as String),
        'gameOver' => GameOver(
          reason: GameOverReason.fromWire(json['reason'] as String),
          loser: json['loser'] as int,
          words: json['words'] as int,
          durationSec: json['durationSec'] as int,
          km: _kmFromJson(json['km']),
        ),
        'error' => ProtocolError(json['code'] as String),
        _ => throw FormatException('Unknown server message "$type"'),
      };

  Match _matchFromJson(Map<String, dynamic> json) {
    final opponent = json['opponent'] as Map<String, dynamic>;
    final hash = opponent['avatarHash'] as String?;

    return Match(
      gameId: json['gameId'] as int,
      opponent: MatchOpponent(
        id: opponent['id'] as int,
        name: opponent['name'] as String,
        avatarHash: hash == null || hash.isEmpty ? null : hash,
        friendship: Friendship.fromWire(opponent['friendship'] as String),
      ),
      youStart: json['youStart'] as bool,
      moveTimeSec: json['moveTimeSec'] as int,
      variant: GameVariant.fromWire(json['variant'] as String?),
      movesPerPlayer: _movesPerPlayer(json['movesPerPlayer']),
    );
  }

  /// A count of moves that makes a game; nothing for the default one
  static int? _movesPerPlayer(Object? value) =>
      value is int && value > 0 ? value : null;

  /// The `variant` field; nothing for the classic game, as an old peer
  /// expects
  static Map<String, Object?> _variantJson(GameVariant variant) =>
      variant == GameVariant.classic ? const {} : {'variant': variant.name};

  static List<String> _featuresFromJson(Map<String, dynamic> json) => [
    for (final feature in json['features'] as List<dynamic>? ?? const [])
      feature as String,
  ];

  static WaitingPlayer _waitingPlayerFromJson(Map<String, dynamic> json) {
    final hash = json['avatarHash'] as String?;

    return WaitingPlayer(
      id: json['id'] as int,
      name: json['name'] as String,
      avatarHash: hash == null || hash.isEmpty ? null : hash,
      variant: GameVariant.fromWire(json['variant'] as String?),
    );
  }

  static Map<int, int>? _kmFromJson(Object? json) => json == null
      ? null
      : {
          for (final entry in (json as Map<String, dynamic>).entries)
            int.parse(entry.key): entry.value as int,
        };
}
