import 'dart:async';

import 'package:clock/clock.dart';
import 'package:lets_play_cities/base/achievements/achievements.dart';
import 'package:lets_play_cities/base/achievements/achievements_service.dart';
import 'package:lets_play_cities/base/data.dart';
import 'package:lets_play_cities/base/dictionary.dart';
import 'package:lets_play_cities/base/game/game_mode.dart';
import 'package:lets_play_cities/base/game/game_result.dart';
import 'package:lets_play_cities/base/game/game_summary.dart';
import 'package:lets_play_cities/base/game/management.dart';
import 'package:lets_play_cities/base/game/player/skip_move_exception.dart';
import 'package:lets_play_cities/base/game/player/surrender_exception.dart';
import 'package:lets_play_cities/base/game/rules/match_rules.dart';
import 'package:lets_play_cities/base/game/turn_gate.dart';
import 'package:lets_play_cities/base/scoring.dart';
import 'package:lets_play_cities/base/users.dart';
import 'package:lets_play_cities/utils/stream_utils.dart';
import 'package:lets_play_cities/utils/string_utils.dart';

class GameSession {
  /// Game participants
  final UsersList usersList;

  /// Current game mode
  final GameMode mode;

  /// Current scoring type mode
  final ScoringType scoringType;

  /// Game scoring service
  final ScoreController scoreController;

  /// An event channel for passing events to handlers
  final AbstractEventChannel eventChannel;

  /// Time limit in seconds per users move
  final int timeLimit;

  /// Holds every move until the next player is ready, `null` when the game
  /// does not wait
  final TurnGate? turnGate;

  /// `true` when a server judges the moves and ends the game. The timer then
  /// only shows the time, and only the server ends the game: by timeout, by
  /// surrender or when a player leaves.
  final bool serverAuthoritative;

  /// How long a surrender waits for the server to end the game before the
  /// game ends here
  static const leaveTimeout = Duration(seconds: 3);

  final AchievementsService _achievements;

  /// What moves bring, how a move that ran out of time ends, when the game
  /// is over and who wins it
  final MatchRules _rules;

  /// The rules of this game, see [_rules]
  MatchRules get rules => _rules;

  /// Called when the game ends, so the setting in effect at that moment counts
  final Difficulty Function() _wordsDifficulty;

  final GameSummaryBuilder _summary = GameSummaryBuilder(clock);

  // This stream will closed automatically by closing [_serviceEvents]
  // ignore: close_sinks
  final _inputEvents = StreamController<GameEvent>.broadcast();

  /// Stream for sending other event types to _inputEvents through event pipeline.
  /// DON'T send events directly. Use [_sendServiceEvent].
  final _serviceEvents = StreamController<GameEvent>.broadcast();

  bool _gameRunning = true;

  /// Ends the game here when the server does not answer a surrender
  Timer? _leaveFallback;

  /// Completes when the last service event has passed the event channel
  Future<void> _serviceEventsSent = Future.value();

  /// Stream containing all events
  Stream<GameEvent> get inputEvents => _inputEvents.stream;

  /// Stream containing all users word checking results
  Stream<WordCheckingResult> get wordCheckingResults => _inputEvents.stream
      .where((event) => event is WordCheckingResult)
      .cast<WordCheckingResult>();

  GameSession({
    required this.mode,
    required this.usersList,
    required this.eventChannel,
    required this.scoringType,
    required this.timeLimit,
    required this.scoreController,
    required this._achievements,
    required this._wordsDifficulty,
    required this._rules,
    Stream<GameEvent> Function(GameSession)? externalEvents,
    this.turnGate,
    this.serverAuthoritative = false,
  }) {
    scoreController.onMoveCombos = _summary.onCombos;
    _externalEvents = externalEvents;
  }

  /// Events from outside the game, such as the server; read once the game
  /// loop listens, so that the events the source keeps until then are not
  /// lost
  Stream<GameEvent> Function(GameSession)? _externalEvents;

  /// The first end of the game that came from outside the moves: from the
  /// server, from the fallback of a surrender or from the event channel. It
  /// ends the game even if it came while no move listened to the service
  /// events.
  OnMoveFinished? _pendingFinish;

  void _listenToExternalEvents() {
    final externalEvents = _externalEvents;
    if (externalEvents == null || !_gameRunning) return;

    _externalEvents = null;
    unawaited(
      externalEvents(this).asyncMap((event) async {
        if (!_gameRunning) return;

        if (event is MoveTimedOut) {
          _onServerSkip(event.owner);

          return;
        }

        if (event is OnMoveFinished &&
            event.endType != MoveFinishType.completed) {
          // The end of the game follows the moves the server counted before
          await _untilSettled();
          if (!_gameRunning) return;

          _pendingFinish ??= event;
        }

        await _sendServiceEvent(event);
      }).drain(),
    );
  }

  /// Returns user attached to the [position]
  /// Throws [StateError] if there is no user attached to the [position].
  User getUserByPosition(Position position) =>
      usersList.getUserByPosition(position);

  String _lastAcceptedWord = '';
  int _playerMovesInGame = 0;

  /// Counts the moves, so that a move ended by its timer ignores the word
  /// its user gives later
  int _moveIndex = 0;

  /// Completes with `true` when the word of the current move that is being
  /// checked is accepted, `null` while no word is checked
  Completer<bool>? _wordInCheck;

  /// Users whose time ran out by the word of the server and whose move has
  /// not been skipped yet. A skip waits here for the move of its user, so
  /// that it is not lost when it comes between two moves.
  final _pendingSkips = <User>[];

  /// Wakes [_untilSettled] when a move begins
  final _settleWaiters = <Completer<void>>[];

  /// Waits until the moves that the server already counted are applied: every
  /// pending skip is taken and no word of the previous move is in check. Gives
  /// up after [settleTimeout], so a server that contradicts itself cannot
  /// keep the game from ending.
  Future<void> _untilSettled() async {
    final deadline = Stopwatch()..start();
    while (_gameRunning && !_isSettled && deadline.elapsed < settleTimeout) {
      final woken = Completer<void>();
      _settleWaiters.add(woken);
      await woken.future.timeout(
        settleTimeout - deadline.elapsed,
        onTimeout: () {},
      );
    }
  }

  /// Every move of the server is applied and the running move has not
  /// begun a check yet
  bool get _isSettled =>
      _pendingSkips.isEmpty &&
      !_skipInFlight &&
      (_wordInCheck?.isCompleted ?? true);

  /// A skip was taken by its move, which has not ended yet
  bool _skipInFlight = false;

  void _wakeSettleWaiters() {
    final waiters = _settleWaiters.toList();
    _settleWaiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) waiter.complete();
    }
  }

  /// How long the end of the game waits for the moves before it
  static const settleTimeout = Duration(seconds: 3);

  /// Looks for a pending skip of the user of the running move; set while a
  /// move listens to [_serverSkipsOf]
  void Function()? _takeServerSkip;

  /// Last accepted word
  String get lastAcceptedWord => _lastAcceptedWord;

  /// Dispatches user input to the current [Player] in users list
  void deliverUserInput(String userInput) {
    usersList.currentPlayer?.onUserInput(userInput);
  }

  /// Dispatches user input to the current [Player] in users list
  void deliverUserMessage(String message) {
    final currentPlayer =
        usersList.currentPlayer ??
        usersList.all.firstWhere((element) => element is Player);

    _sendServiceEvent(MessageEvent(message, currentPlayer));
  }

  /// Sends service event to _serviceEvents pipe. Events pass the channel one
  /// after another: a stream cannot be added while another one is.
  Future _sendServiceEvent(GameEvent event) {
    final sent = _serviceEventsSent.then((_) async {
      if (_serviceEvents.isClosed) return;

      await _serviceEvents.addStream(
        eventChannel.sendEvent(event).map((result) {
          if (result is OnMoveFinished &&
              result.endType != MoveFinishType.completed) {
            _pendingFinish ??= result;
          }

          return result;
        }),
      );
    });
    _serviceEventsSent = sent.catchError((_) {});

    return sent;
  }

  /// Finishes the current game and surrenders the player
  /// if it is a current user now.
  /// On server authority the server is asked to end the game instead: see
  /// [leaveTimeout].
  Future surrender() async {
    if (serverAuthoritative) return _leave();

    _gameRunning = false;
    turnGate?.cancel();

    await _sendServiceEvent(
      OnMoveFinished(
        usersList.currentPlayer == null
            ? MoveFinishType.disconnected
            : MoveFinishType.surrender,
        usersList.currentPlayer ??
            usersList.all.firstWhere((user) => user is Player),
      ),
    );
  }

  /// Asks the server to end the game with the loss of the player. The game
  /// ends with the answer of the server, or here as a surrender after
  /// [leaveTimeout].
  Future<void> _leave() async {
    if (!_gameRunning || _leaveFallback != null) return;

    final owner = usersList.all.firstWhere((user) => user is Player);
    _leaveFallback = Timer(leaveTimeout, () {
      if (!_gameRunning) return;

      // The game loop ends the game with it, even between two moves
      final finish = OnMoveFinished(MoveFinishType.surrender, owner);
      _pendingFinish ??= finish;
      _sendServiceEvent(finish);
    });

    await _sendServiceEvent(LeaveRequested(owner));
  }

  /// Runs game processing loop
  /// When the game finishes returns [GameResult]
  Future<GameResult> runMoves() async {
    GameEvent? event;
    try {
      await for (event in _runMoves()) {
        _inputEvents.sink.add(event);
      }
    } finally {
      _leaveFallback?.cancel();
      await _inputEvents.close();
    }

    if (event is OnMoveFinished) {
      if (event.endType == MoveFinishType.completed) {
        throw ('This move type should not finish the game!');
      }

      final summary = _summary.build();

      // Update achievements
      if (_rules.countsStats) await _updateAchievements();

      final gameResults = _rules.result(
        users: usersList,
        owner: usersList.all.whereType<Player>().first,
        finish: event,
        summary: summary,
        serverAuthoritative: serverAuthoritative,
      );

      if (_rules.countsStats) {
        scoreController.onGameFinished(gameResults);
        scoreController.commit();
      }

      return gameResults;
    }

    throw ('Game has finished without ending with [OnMoveFinished] event');
  }

  Stream<GameEvent> _runMoves() async* {
    // Await for UI to built
    // otherwise we can lose first [OnUserSwitchedEvent] in UI layer
    await Future.delayed(Duration(milliseconds: 150));

    _listenToExternalEvents();

    while (_gameRunning) {
      final externalFinish = _pendingFinish;
      if (externalFinish != null) {
        _gameRunning = false;
        yield externalFinish;
        return;
      }

      final gate = turnGate;
      if (gate != null) {
        await gate.waitFor(usersList.current);

        // Cancelled while waiting: the waiting player leaves the game, as
        // when the input of a move is closed.
        if (!_gameRunning) {
          yield OnMoveFinished(MoveFinishType.surrender, usersList.current);
          return;
        }
      }

      _summary.start();

      final move = ++_moveIndex;
      _wordInCheck = null;
      _skipInFlight = false;
      _wakeSettleWaiters();

      OnMoveFinished? finish;
      yield* mergeStreamsWhile(
        [
          _createTimer(move),
          _makeMoveForCurrentUser(move),
          _serverSkipsOf(move),
          _serviceEvents.stream,
        ],
        (element) {
          final isMoveFinished = element is OnMoveFinished;

          if (element is OnMoveFinished) {
            finish = element;

            if (element.endType != MoveFinishType.completed) {
              _gameRunning = false;
            }
          }
          return !isMoveFinished;
        },
      );

      final completed = finish;

      // A server ends a game of Route itself, and says who lost
      if (_gameRunning &&
          !serverAuthoritative &&
          completed != null &&
          completed.endType == MoveFinishType.completed &&
          _rules.isOver) {
        _gameRunning = false;
        yield OnMoveFinished(
          MoveFinishType.routeCompleted,
          completed.finishRequester,
        );
        return;
      }
    }
  }

  /// Starts game turn [move] for current user.
  Stream<GameEvent> _makeMoveForCurrentUser(int move) async* {
    final lastSuitableChar = findLastSuitableChar(_lastAcceptedWord);
    final currentUser = usersList.current;

    // Send current user switching event
    yield* eventChannel.sendEvent(
      OnUserSwitchedEvent(currentUser, usersList.all),
    );

    // Update the first char
    yield* eventChannel.sendEvent(OnFirstCharChanged(lastSuitableChar));

    while (_gameRunning) {
      String city;
      try {
        city = await currentUser.onCreateWord(lastSuitableChar);
      } on SurrenderException catch (e) {
        // A network opponent's move ends when the player leaves the game
        yield OnMoveFinished(MoveFinishType.surrender, e.target);
        return;
      } on SkipMoveException catch (e) {
        if (!_endMove(move)) return;

        yield* _skipMove(e.target);
        return;
      }

      // The timer ended the move while the word was being made
      if (move != _moveIndex) return;

      // A word that is being checked wins over the end of the time: the
      // endpoint may already have counted it
      final check = Completer<bool>();
      _wordInCheck = check;

      try {
        final results = eventChannel.sendEvent(RawWordEvent(city, currentUser));
        await for (final event in results) {
          if (event is Accepted) check.complete(true);

          yield event;

          if (event is Accepted) {
            if (event.owner is Player) _playerMovesInGame++;
            _summary.onAccepted(
              event.owner,
              event.word,
              event.countryCode ?? 0,
            );

            _lastAcceptedWord = event.word;
            usersList.switchToNext();
            yield OnMoveFinished(MoveFinishType.completed, currentUser);
            return;
          }
        }
      } finally {
        if (!check.isCompleted) check.complete(false);
        _wakeSettleWaiters();
      }
    }
  }

  /// Remembers that the server skipped the move of [user] and skips it as
  /// soon as it is the move of [user]
  void _onServerSkip(User user) {
    _pendingSkips.add(user);
    _takeServerSkip?.call();
  }

  /// Emits the skip of [move] when the server skipped the move of its user.
  /// Not a generator: a cancelled generator would still run its code after
  /// the move, and take the skip of the next one.
  Stream<GameEvent> _serverSkipsOf(int move) {
    late final StreamController<GameEvent> skips;
    var listening = false;

    void take() {
      if (!listening || !_gameRunning) return;

      // Skips apply in the order the server sent them: the first one waits
      // for its user even if the user of a later one has the move
      if (_pendingSkips.isEmpty ||
          !identical(_pendingSkips.first, usersList.current) ||
          !_endMove(move)) {
        return;
      }

      final user = _pendingSkips.removeAt(0);
      _skipInFlight = true;
      listening = false;
      unawaited(
        skips
            .addStream(_skipAfterCheck(user))
            .then((_) => skips.close(), onError: (_) => skips.close()),
      );
    }

    skips = StreamController<GameEvent>(
      onListen: () {
        listening = true;
        _takeServerSkip = take;
        take();
      },
      onCancel: () {
        listening = false;
        if (_takeServerSkip == take) _takeServerSkip = null;
      },
    );

    return skips.stream;
  }

  /// A word that is being checked is judged by the server too: the skip
  /// waits for the verdict
  Stream<GameEvent> _skipAfterCheck(User user) async* {
    final check = _wordInCheck;
    if (check != null && await check.future) return;

    yield* _skipMove(user);
  }

  /// Ends [move] for good; `false` when it has already ended
  bool _endMove(int move) {
    if (move != _moveIndex) return false;

    _moveIndex++;
    return true;
  }

  /// Skips the move of [user]: the letter stays, the move passes on
  Stream<GameEvent> _skipMove(User user) async* {
    yield* eventChannel.sendEvent(MoveSkipped(user));
    _rules.onSkipped(user);
    usersList.switchToNext();
    yield OnMoveFinished(MoveFinishType.completed, user);
  }

  Stream<GameEvent> _createTimer(int move) async* {
    if (timeLimit == 0) return;
    yield* Stream.periodic(
          const Duration(seconds: 1),
          (tick) => timeLimit - tick,
        )
        .map((secondsLeft) => TimeEvent(secondsLeft))
        .take(timeLimit + 1)
        .takeWhile((_) => _gameRunning);

    // On server authority only the server ends a move that ran out of time
    if (serverAuthoritative) return;

    final current = usersList.current;

    switch (_rules.onTimeout(current)) {
      case TimeoutAction.endGame:
        yield OnMoveFinished(MoveFinishType.timeout, current);
      case TimeoutAction.skip:
        // Ends the move before the user gives a word, so the word is ignored
        if (!_endMove(move)) return;

        // The word in check ends the move itself when it is accepted
        final check = _wordInCheck;
        if (check != null && await check.future) return;

        yield* _skipMove(current);
    }
  }

  Future cancel() async {
    _gameRunning = false;
    _leaveFallback?.cancel();
    turnGate?.cancel();
    _wakeSettleWaiters();

    await usersList.close();
    await _serviceEvents.close();
  }

  // Checks for achievements type when game ends
  Future<void> _updateAchievements() async {
    final playerScore = usersList.all.whereType<Player>().first.score;

    final nonEmptyScore = playerScore > 0;

    if (nonEmptyScore) {
      await _achievements.unlockAchievement(
        Achievement.write15Cities,
        _playerMovesInGame,
      );
      await _achievements.unlockAchievement(
        Achievement.write80Cities,
        _playerMovesInGame,
      );
      await _achievements.unlockAchievement(
        Achievement.write500Cities,
        _playerMovesInGame,
      );
      await _achievements.unlockAchievement(
        Achievement.reachScore1000Pts,
        playerScore,
      );
      await _achievements.unlockAchievement(
        Achievement.reachScore5000Pts,
        playerScore,
      );
      await _achievements.unlockAchievement(
        Achievement.reachScore25000Pts,
        playerScore,
      );

      if (_playerMovesInGame >= 50) {
        await _achievements.unlockAchievement(Achievement.write50CitiesInGame);
      }
      if (_playerMovesInGame >= 100) {
        await _achievements.unlockAchievement(Achievement.write100CitiesInGame);
      }

      final difficulty = _wordsDifficulty();

      if (difficulty == Difficulty.hard) {
        await _achievements.unlockAchievement(Achievement.playInHardMode);
      }
      if (mode == GameMode.network) {
        await _achievements.unlockAchievement(Achievement.playOnline3Times);
      }
      if (mode != GameMode.playerVsPlayer) {
        await _achievements.submitScore(playerScore);
      }
    }
  }
}
