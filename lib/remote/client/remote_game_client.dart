import 'dart:async';
import 'dart:developer' as developer;

import 'package:lets_play_cities/app_config.dart';
import 'package:lets_play_cities/base/game/game_config.dart';
import 'package:lets_play_cities/base/game/game_mode.dart';
import 'package:lets_play_cities/base/game/management.dart';
import 'package:lets_play_cities/base/game/player/surrender_exception.dart';
import 'package:lets_play_cities/base/game_session.dart';
import 'package:lets_play_cities/base/users.dart';
import 'package:lets_play_cities/remote/auth.dart';
import 'package:lets_play_cities/remote/exceptions.dart';
import 'package:lets_play_cities/remote/game_connection.dart';
import 'package:lets_play_cities/remote/handlers/network_interceptor.dart';
import 'package:lets_play_cities/remote/model/lps_user.dart';
import 'package:lets_play_cities/remote/protocol/game_messages.dart';
import 'package:lets_play_cities/remote/remote_player.dart';

/// Plays on the game server over the shared [GameConnection]: finds an
/// opponent or invites a friend, then plays the game the server judges.
class RemoteGameClient {
  /// The longest chat message the server accepts, in code points
  static const maxChatLength = 200;

  /// Per connection: answers with `leave` the match that the server made
  /// before it got a `cancel`. Shared by the clients of one connection, so
  /// that a new request of any of them keeps its own match.
  static final _lateMatchGuards = Expando<StreamSubscription<Object?>>();

  /// Per connection: the game of its last match, whichever client built it.
  /// The server plays one game per user, so a game that runs holds the
  /// connection for every client of it.
  static final _games = Expando<RemoteGame>();

  /// `true` while the game of the last match on [connection] runs
  static bool isGameRunningOn(GameConnection connection) =>
      connection.isConnected && _games[connection]?.isRunning == true;

  final GameConnection _connection;

  /// Whether the server is a LAN host rather than the main server: a local
  /// game is played in [GameMode.multiplayer] instead of [GameMode.network].
  final bool isLocal;

  /// The server of the avatars, also in a LAN game; `null` shows no avatars
  final AppConfig? _pictureConfig;

  /// Whether the player wants the chat
  final bool _chatEnabled;

  /// The user the server welcomed
  LpsUser? _me;

  /// The game of the last [configFor]
  RemoteGame? _game;

  RemoteGameClient(
    this._connection, {
    required this.isLocal,
    this._pictureConfig,
    this._chatEnabled = true,
  });

  /// Opens the connection unless it is open. Returns the user that the
  /// server welcomed.
  Future<LpsUser> connect() async => _me = await _connection.ensureConnected();

  /// `true` when the server of the open connection hosts games of Route
  bool get serverHasRoute => _connection.serverHasRoute;

  /// Enters the queue of random matching for games of [variant]. Asking for
  /// another variant from the queue moves to its queue. A LAN host plays its
  /// own variant, so a LAN client names none.
  Future<void> find([GameVariant variant = GameVariant.classic]) =>
      _sendWhenConnected(
        Find(variant: isLocal ? GameVariant.classic : variant),
      );

  /// Invites friend [userId] to a game of [variant]
  Future<void> invite(
    int userId, [
    GameVariant variant = GameVariant.classic,
  ]) => _sendWhenConnected(Invite(userId, variant: variant));

  /// Answers the invitation of [userId]. A decline starts no game, so a
  /// match that crosses an earlier cancel is still left.
  Future<void> reply(int userId, bool accept) => _sendWhenConnected(
    InviteReply(userId, accept: accept),
    isRequest: accept,
  );

  Future<void> _sendWhenConnected(
    ClientGameMessage message, {
    bool isRequest = true,
  }) async {
    // The next match answers this request
    if (isRequest) _disarmLateMatchGuard();

    await connect();

    _connection.send(message);
  }

  /// Leaves the queue or withdraws the invitation. A match that crosses the
  /// `cancel` is left at once, so no game runs that nobody plays. Does
  /// nothing without a connection or while a game runs.
  void cancel() {
    if (!_connection.isConnected || isGameRunning) return;

    _armLateMatchGuard();
    _connection.send(const Cancel());
  }

  void _armLateMatchGuard() {
    _disarmLateMatchGuard();

    _lateMatchGuards[_connection] = _connection.messages.listen((message) {
      if (message is! Match) return;

      _disarmLateMatchGuard();
      leaveMatch();
    });
  }

  /// Leaves the game of a match that this client will not play, without
  /// building it
  void leaveMatch() {
    try {
      _connection.send(const Leave());
    } on RemoteIOException {
      // The server ends the game of a lost connection itself
    }
  }

  void _disarmLateMatchGuard() {
    final guard = _lateMatchGuards[_connection];
    _lateMatchGuards[_connection] = null;
    unawaited(guard?.cancel());
  }

  /// Leaves the game of the last match unless it is over and stops
  /// listening to it, e.g. when no screen is left to play it
  Future<void> quitGame() async => _game?.quit();

  /// `true` while the game of the last match runs but no game screen has
  /// read its events
  bool get hasUnclaimedGame {
    final game = _game;

    return game != null && game.isRunning && !game._claimed;
  }

  /// `true` while a game runs on the connection, also one that another
  /// client of it started
  bool get isGameRunning => isGameRunningOn(_connection);

  /// Closes the connection unless a game runs on it, also one of another
  /// client; the next request opens it again
  Future<void> disconnect() async {
    if (isGameRunning) return;

    await _connection.close();
  }

  /// What the server says while the client waits: listen before [find],
  /// [invite] or [reply], the connection keeps nothing for later listeners.
  Stream<WaitingEvent> get waiting =>
      _connection.messages.where((m) => m is WaitingEvent).cast<WaitingEvent>();

  /// Emits each time the connection ends
  Stream<GameConnectionClose> get closes => _connection.closes;

  /// The game that [match] starts. Call it as soon as the match arrives:
  /// from then on the game keeps the moves and messages of the server until
  /// the game screen reads them.
  GameConfig configFor(Match match) {
    final me = _me;
    if (me == null) {
      throw StateError('The match came before the welcome of the server');
    }

    _game?._abandon();

    final owner = Player(
      RemoteAccount(
        me,
        avatarUrl: _avatarUrl(me.id, me.avatarHash),
        canReceiveMessages: _chatEnabled,
      ),
    );
    final game = _game = _games[_connection] = RemoteGame._(
      _connection,
      me.id,
      owner,
    );
    final opponent = RemotePlayer(
      AdvancedAccountInfo(
        userId: match.opponent.id,
        name: match.opponent.name,
        pictureUrl: _avatarUrl(match.opponent.id, match.opponent.avatarHash),
        canReceiveMessages: true,
      ),
      game,
    );
    game._start(opponent);

    return GameConfig(
      gameMode: isLocal ? GameMode.multiplayer : GameMode.network,
      variant: match.variant,
      usersListOverride: UsersList(
        match.youStart ? [owner, opponent] : [opponent, owner],
      ),
      timeLimitOverride: match.moveTimeSec,
      movesPerPlayer: match.movesPerPlayer,
      externalEventSource: (_) {
        game._claimed = true;

        return game._events.stream;
      },
      additionalEventHandlers: [NetworkInterceptor(this)],
    );
  }

  String? _avatarUrl(int id, String? hash) {
    final config = _pictureConfig;

    return config == null ? null : avatarUrlOf(config, id, hash);
  }

  /// Sends the own [word] and returns the verdict of the server on it, or
  /// `null` when the game ended first
  Future<WordResultMsg?> sendWord(String word) async =>
      await _game?._sendWord(word);

  /// Sends a chat message, cut to [maxChatLength] characters
  void sendChat(String text) => _game?._send(
    ChatMsg(String.fromCharCodes(text.runes.take(maxChatLength))),
  );

  /// Surrenders the running game; the server answers with `gameOver`. Throws
  /// [RemoteIOException] when the connection is lost.
  void leave() => _game?._leave();
}

/// One game on the server: keeps what the server says about it from the
/// match until the game ends
class RemoteGame {
  final GameConnection _connection;
  final int _me;
  final Player _owner;
  late final RemotePlayer _opponent;

  /// Chat messages and the end of the game, kept until the game reads them
  final _events = StreamController<GameEvent>();

  /// Words of the opponent that no move has taken yet, with the kilometres
  /// the server counted for them in a game of Route
  final _opponentWords = <({String word, int? km})>[];
  Completer<({String word, int? km})>? _nextWord;

  final _ended = Completer<void>();
  final _subscriptions = <StreamSubscription<Object?>>[];
  bool _leaveSent = false;

  /// A game screen reads the events of this game
  bool _claimed = false;

  RemoteGame._(this._connection, this._me, this._owner);

  void _start(RemotePlayer opponent) {
    _opponent = opponent;
    _subscriptions
      ..add(_connection.messages.listen(_onMessage))
      ..add(
        _connection.closes.listen(
          (close) => close.reason == ProtocolError.replaced
              ? _end(OnMoveFinished(MoveFinishType.replaced, _owner))
              : _lose(),
        ),
      );
  }

  /// `false` once the game is over
  bool get isRunning => !_ended.isCompleted;

  int get _opponentId => (_opponent.accountInfo as AdvancedAccountInfo).userId;

  void _onMessage(ServerGameMessage message) {
    switch (message) {
      case WordResultMsg(:final by, :final text, :final status, :final km)
          when by == _opponentId && status == WordStatus.accepted:
        _addOpponentWord(text, km);
      case SkipMsg(:final by) when by == _opponentId:
        _events.add(MoveTimedOut(_opponent));
      case SkipMsg(:final by) when by == _me:
        _events.add(MoveTimedOut(_owner));
      case ChatIn(:final by, :final text)
          when by == _opponentId && _owner.isMessagesAllowed:
        _events.add(MessageEvent(text, _opponent));
      case GameOver(:final reason, :final loser, :final km):
        _endAfterWords(
          OnMoveFinished(
            switch (reason) {
              GameOverReason.timeout => MoveFinishType.timeout,
              GameOverReason.surrender => MoveFinishType.surrender,
              GameOverReason.routeCompleted => MoveFinishType.routeCompleted,
              // Only the connection that another device ousted hears that its
              // own user left
              GameOverReason.opponentLeft when loser == _me =>
                MoveFinishType.replaced,
              GameOverReason.opponentLeft => MoveFinishType.disconnected,
            },
            loser == _opponentId ? _opponent : _owner,
            // Nobody lost a route of equal kilometres
            isDraw: reason == GameOverReason.routeCompleted && loser == 0,
            km: km == null ? null : _kmByUser(km),
          ),
        );
      case ProtocolError(code: ProtocolError.replaced):
        // Another device signed in: the server counts the game as lost
        _end(OnMoveFinished(MoveFinishType.replaced, _owner));
      case ProtocolError(:final code):
        developer.log('Game server error: $code', name: 'RemoteGame');
      default:
        break;
    }
  }

  /// The kilometres of a game of Route by the users of this game
  Map<User, int> _kmByUser(Map<int, int> km) {
    final result = Map<User, int>.identity();
    if (km[_me] case final own?) result[_owner] = own;
    if (km[_opponentId] case final other?) result[_opponent] = other;

    return result;
  }

  void _addOpponentWord(String word, int? km) {
    final next = _nextWord;
    final entry = (word: word, km: km);
    if (next != null) {
      _nextWord = null;
      next.complete(entry);
    } else {
      _opponentWords.add(entry);
    }
  }

  /// The next word that the server accepted from the opponent, with the
  /// kilometres it counted for it in a game of Route
  Future<({String word, int? km})> nextOpponentWord() {
    if (_opponentWords.isNotEmpty) {
      final word = _opponentWords.removeAt(0);
      final end = _deferredEnd;
      if (end != null && _opponentWords.isEmpty) {
        _deferredEnd = null;
        // After the move that took the word has reached its check
        Timer.run(() => _end(end));
      }

      return Future.value(word);
    }

    return (_nextWord ??= Completer<({String word, int? km})>()).future;
  }

  /// The end of the game that waits for the words of the opponent that came
  /// before it to be taken by their moves
  OnMoveFinished? _deferredEnd;

  /// Ends the game with [finish] once every word that the server accepted
  /// before it is taken, so that the end does not cut the last moves off
  void _endAfterWords(OnMoveFinished finish) {
    if (_opponentWords.isEmpty) {
      _end(finish);
    } else {
      if (_deferredEnd != null) return;

      _deferredEnd = finish;
      // A server that sent a word out of turn must not hold the game forever
      Timer(GameSession.settleTimeout, () {
        final end = _deferredEnd;
        if (end == null) return;

        _deferredEnd = null;
        _end(end);
      });
    }
  }

  /// The connection is gone: the server counts the game as lost
  void _lose() => _end(OnMoveFinished(MoveFinishType.disconnected, _owner));

  void _end(OnMoveFinished finish) {
    if (!isRunning) return;

    _events.add(finish);
    _release();
  }

  /// Stops listening to the connection, which outlives the game
  void _release() {
    if (!_ended.isCompleted) _ended.complete();

    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    unawaited(_events.close());
  }

  Future<WordResultMsg?> _sendWord(String word) async {
    if (!isRunning) return null;

    final verdict = Completer<WordResultMsg?>();
    final subscription = _connection.messages.listen((message) {
      if (verdict.isCompleted) return;

      if (message is WordResultMsg && message.by == _me) {
        verdict.complete(message);
      } else if (message case ProtocolError(code: ProtocolError.invalidState)) {
        // The server did not take the word as a move. Other errors, like
        // rate_limited of an invitation, are not about the word.
        verdict.complete(null);
      }
    });
    unawaited(
      _ended.future.then((_) {
        if (!verdict.isCompleted) verdict.complete(null);
      }),
    );

    try {
      _connection.send(WordMsg(word));

      return await verdict.future;
    } on RemoteIOException {
      _lose();

      return null;
    } finally {
      await subscription.cancel();
    }
  }

  void _send(ClientGameMessage message) {
    if (!isRunning) return;

    try {
      _connection.send(message);
    } on RemoteIOException {
      _lose();
    }
  }

  void _leave() {
    if (!isRunning || _leaveSent) return;

    _connection.send(const Leave());
    _leaveSent = true;
  }

  /// Leaves the game unless it is over and stops listening to it. The
  /// connection stays open for the next game.
  Future<void> quit() async {
    if (isRunning) {
      try {
        _leave();
      } on RemoteIOException {
        // The server ends the game of a lost connection itself
      }
    }

    _abandon();
  }

  /// Stops listening to the game and ends the move the opponent was making
  /// with a surrender of the owner: the owner is the one who left
  void _abandon() {
    _release();

    final next = _nextWord;
    _nextWord = null;
    next?.completeError(SurrenderException(_owner, true));
  }
}
