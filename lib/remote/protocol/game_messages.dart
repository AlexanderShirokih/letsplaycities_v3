import 'package:equatable/equatable.dart';
import 'package:lets_play_cities/base/game/game_variant.dart';
import 'package:lets_play_cities/remote/model/lps_user.dart';
import 'package:lets_play_cities/remote/model/social.dart';

/// Message that the client sends over `WS /v1/game`
sealed class ClientGameMessage extends Equatable {
  const ClientGameMessage();

  @override
  List<Object?> get props => [];
}

/// The one extra ability of protocol 1: the Route variant
const routeFeature = 'route';

/// First message of a connection
class Hello extends ClientGameMessage {
  final int protocol;
  final String client;
  final String name;

  /// What the client can do beyond the classic game, e.g. [routeFeature]
  final List<String> features;

  const Hello({
    required this.protocol,
    required this.client,
    this.name = '',
    this.features = const [],
  });

  @override
  List<Object?> get props => [protocol, client, name, features];
}

/// Enters the queue of random matching. A client that already waits in the
/// queue of another variant moves to the queue of [variant].
class Find extends ClientGameMessage {
  final GameVariant variant;

  const Find({this.variant = GameVariant.classic});

  @override
  List<Object?> get props => [variant];
}

/// Invites a friend to a game of [variant]
class Invite extends ClientGameMessage {
  final int userId;
  final GameVariant variant;

  const Invite(this.userId, {this.variant = GameVariant.classic});

  @override
  List<Object?> get props => [userId, variant];
}

/// Answers the invitation of [userId]
class InviteReply extends ClientGameMessage {
  final int userId;
  final bool accept;

  const InviteReply(this.userId, {required this.accept});

  @override
  List<Object?> get props => [userId, accept];
}

/// Leaves the queue or withdraws the invitation
class Cancel extends ClientGameMessage {
  const Cancel();
}

/// A move
class WordMsg extends ClientGameMessage {
  final String text;

  const WordMsg(this.text);

  @override
  List<Object?> get props => [text];
}

/// A chat message to the opponent
class ChatMsg extends ClientGameMessage {
  final String text;

  const ChatMsg(this.text);

  @override
  List<Object?> get props => [text];
}

/// Surrenders
class Leave extends ClientGameMessage {
  const Leave();
}

/// Message that the server sends over `WS /v1/game`
sealed class ServerGameMessage extends Equatable {
  const ServerGameMessage();

  @override
  List<Object?> get props => [];
}

/// What the server says while the client waits for a game: [Queued],
/// [InviteStatus], [Match] or [ProtocolError]
sealed class WaitingEvent {}

/// Answer to [Hello]
class Welcome extends ServerGameMessage {
  final LpsUser user;

  /// What the server can do beyond the classic game; none for an old server
  final List<String> features;

  const Welcome(this.user, {this.features = const []});

  @override
  List<Object?> get props => [user, features];
}

/// A person who waits in a queue of another variant
class WaitingPlayer extends Equatable {
  final int id;
  final String name;
  final String? avatarHash;
  final GameVariant variant;

  const WaitingPlayer({
    required this.id,
    required this.name,
    this.avatarHash,
    required this.variant,
  });

  @override
  List<Object?> get props => [id, name, avatarHash, variant];
}

/// The people who wait in the queues of other variants, in the order they
/// joined; empty when nobody does. Only a client of the Route feature that
/// waits gets it.
class Waiting extends ServerGameMessage implements WaitingEvent {
  final List<WaitingPlayer> players;

  const Waiting(this.players);

  @override
  List<Object?> get props => [players];
}

/// The time of user [by] ran out: the move passes on without a city. Only in
/// a game of Route.
class SkipMsg extends ServerGameMessage {
  final int by;

  const SkipMsg(this.by);

  @override
  List<Object?> get props => [by];
}

/// The client waits in the queue
class Queued extends ServerGameMessage implements WaitingEvent {
  const Queued();
}

/// What happened to an invitation
enum InviteStatusKind {
  sent,
  declined,
  busy,
  offline,
  notFriends,
  blocked,
  expired,

  /// The invited friend has an app without Route
  outdated;

  /// Returns the status the protocol names [wire]. Throws [FormatException]
  /// for an unknown name.
  static InviteStatusKind fromWire(String wire) => values.firstWhere(
    (value) => value.name == wire,
    orElse: () => throw FormatException('Unknown invite status "$wire"'),
  );
}

class InviteStatus extends ServerGameMessage implements WaitingEvent {
  final int userId;
  final InviteStatusKind status;

  const InviteStatus(this.userId, this.status);

  @override
  List<Object?> get props => [userId, status];
}

/// The opponent of a game
class MatchOpponent extends Equatable {
  final int id;
  final String name;
  final String? avatarHash;
  final Friendship friendship;

  const MatchOpponent({
    required this.id,
    required this.name,
    this.avatarHash,
    required this.friendship,
  });

  @override
  List<Object?> get props => [id, name, avatarHash, friendship];
}

/// A game has started
class Match extends ServerGameMessage implements WaitingEvent {
  final int gameId;
  final MatchOpponent opponent;
  final bool youStart;
  final int moveTimeSec;

  /// The rules of the game
  final GameVariant variant;

  /// How many moves each player has in a game of Route, `null` in the
  /// classic game
  final int? movesPerPlayer;

  const Match({
    required this.gameId,
    required this.opponent,
    required this.youStart,
    required this.moveTimeSec,
    this.variant = GameVariant.classic,
    this.movesPerPlayer,
  });

  @override
  List<Object?> get props => [
    gameId,
    opponent,
    youStart,
    moveTimeSec,
    variant,
    movesPerPlayer,
  ];
}

/// Verdict of the server on a move
enum WordStatus {
  accepted,
  alreadyUsed,
  unknown,
  wrongLetter,
  notYourTurn;

  /// Returns the status the protocol names [wire]. Throws [FormatException]
  /// for an unknown name.
  static WordStatus fromWire(String wire) => values.firstWhere(
    (value) => value.name == wire,
    orElse: () => throw FormatException('Unknown word status "$wire"'),
  );
}

/// A move of user [by] and its verdict
class WordResultMsg extends ServerGameMessage {
  final int by;
  final String text;
  final WordStatus status;

  /// Kilometres the accepted city brought in a game of Route, `null`
  /// otherwise
  final int? km;

  const WordResultMsg(this.by, this.text, this.status, {this.km});

  @override
  List<Object?> get props => [by, text, status, km];
}

/// A chat message from user [by]
class ChatIn extends ServerGameMessage {
  final int by;
  final String text;

  const ChatIn(this.by, this.text);

  @override
  List<Object?> get props => [by, text];
}

/// Why a game ended
enum GameOverReason {
  timeout,
  opponentLeft,
  surrender,

  /// Every player made the moves of a game of Route
  routeCompleted;

  /// Returns the reason the protocol names [wire]. Throws [FormatException]
  /// for an unknown name.
  static GameOverReason fromWire(String wire) => values.firstWhere(
    (value) => value.name == wire,
    orElse: () => throw FormatException('Unknown game over reason "$wire"'),
  );
}

/// The game has ended; [loser] is the id of the user that lost, 0 for a draw
/// of Route
class GameOver extends ServerGameMessage {
  final GameOverReason reason;
  final int loser;
  final int words;
  final int durationSec;

  /// Kilometres by user id in a game of Route, `null` in the classic game
  final Map<int, int>? km;

  const GameOver({
    required this.reason,
    required this.loser,
    required this.words,
    required this.durationSec,
    this.km,
  });

  @override
  List<Object?> get props => [reason, loser, words, durationSec, km];
}

/// The server rejected a message: `bad_message`, `hello_required`,
/// `invalid_state`, `unsupported_protocol`, `replaced`, `rate_limited`
class ProtocolError extends ServerGameMessage implements WaitingEvent {
  /// Another connection of the same user ousted this one
  static const replaced = 'replaced';

  /// An invitation came sooner than 2 s after the previous one
  static const rateLimited = 'rate_limited';

  /// The message does not fit the state of the user on the server
  static const invalidState = 'invalid_state';

  /// The server does not speak the protocol of `hello`
  static const unsupportedProtocol = 'unsupported_protocol';

  /// The frame is not a message of the protocol
  static const badMessage = 'bad_message';

  /// A message came before `hello`
  static const helloRequired = 'hello_required';

  final String code;

  const ProtocolError(this.code);

  @override
  List<Object?> get props => [code];
}
