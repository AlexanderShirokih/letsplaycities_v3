@Timeout(Duration(seconds: 20))
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lets_play_cities/base/achievements/achievements_service.dart';
import 'package:lets_play_cities/base/dictionary.dart';
import 'package:lets_play_cities/base/dictionary/countrycode_overrides.dart';
import 'package:lets_play_cities/base/dictionary/impl/dictionary_impl.dart';
import 'package:lets_play_cities/base/game/game_config.dart';
import 'package:lets_play_cities/base/game/game_result.dart';
import 'package:lets_play_cities/base/game/game_session_factory.dart';
import 'package:lets_play_cities/base/game/management.dart';
import 'package:lets_play_cities/base/game/player/default_player_names.dart';
import 'package:lets_play_cities/base/game/rules/route_rules.dart';
import 'package:lets_play_cities/base/game_session.dart';
import 'package:lets_play_cities/base/geo/route_data.dart';
import 'package:lets_play_cities/base/preferences.dart';
import 'package:lets_play_cities/base/scoring.dart';
import 'package:lets_play_cities/base/users.dart';
import 'package:lets_play_cities/remote/client/remote_game_client.dart';
import 'package:lets_play_cities/remote/model/social.dart';
import 'package:lets_play_cities/remote/protocol/game_messages.dart';
import 'package:lets_play_cities/remote/remote_player.dart';

import '../../base/geo/geo_test_data.dart';
import '../fake_game_connection.dart';

class _FakePreferences extends Fake implements GamePreferences {
  @override
  ScoringType scoringType = ScoringType.byScore;

  @override
  int timeLimit = 0;

  @override
  Difficulty wordsDifficulty = Difficulty.easy;

  @override
  bool correctionEnabled = false;
}

class _NoExclusions implements ExclusionsService {
  @override
  String checkForExclusion(String city) => '';

  @override
  String? getAlternativeName(String city) => null;

  @override
  bool hasNoExclusions(String input) => true;
}

class _NoOverrides implements CountryCodeOverrides {
  @override
  int? findOverride(String word) => null;
}

class _NoAchievements extends Fake implements AchievementsService {}

const _me = 1;
const _opponentId = 2;

/// Cities that begin and end with "а": any of them follows any other
const _cities = ['аба', 'ава', 'ага', 'ада', 'аеа', 'ажа', 'аза'];

Match _match({
  bool youStart = true,
  GameVariant variant = GameVariant.route,
  int movesPerPlayer = 15,
}) => Match(
  gameId: 5,
  opponent: const MatchOpponent(
    id: _opponentId,
    name: 'Пётр',
    friendship: Friendship.none,
  ),
  youStart: youStart,
  moveTimeSec: 30,
  variant: variant,
  movesPerPlayer: variant == GameVariant.route ? movesPerPlayer : null,
);

/// A game of Route on the game server, over a fake connection
class _NetworkGame {
  final connection = FakeGameConnection();
  late final RemoteGameClient client;
  late final GameConfig config;
  late final GameSession session;
  GameResult? result;

  _NetworkGame() {
    client = RemoteGameClient(connection, isLocal: false);
  }

  static Future<_NetworkGame> start({
    bool youStart = true,
    int movesPerPlayer = 15,
  }) async {
    final game = _NetworkGame();
    await game.client.find(GameVariant.route);
    game.config = game.client.configFor(
      _match(youStart: youStart, movesPerPlayer: movesPerPlayer),
    );

    final prefs = _FakePreferences();
    final dictionary = DictionaryServiceImpl({
      for (final city in _cities)
        city: CityProperties(difficulty: 0, countryCode: 1),
    });
    final routeData = RouteData(
      dictionary,
      geoIndexOf({
        for (var i = 0; i < _cities.length; i++)
          _cities[i]: (i * 0x90000, i * 0x31000 - 0x400000),
      }),
      emptyWorld(),
    );

    game.session = GameSessionFactory.createForGameMode(
      preferences: prefs,
      config: game.config,
      exclusions: _NoExclusions(),
      dictionary: DictionaryDecorator(dictionary, prefs),
      codeOverrides: _NoOverrides(),
      scoreController: ScoreController(
        ScoringSet.initial(),
        ScoringType.byScore,
        game.config.gameMode,
        (_) {},
      ),
      achievements: _NoAchievements(),
      playerNames: const DefaultPlayerNames(
        player: 'player',
        android: 'android',
        firstPlayer: 'first',
        secondPlayer: 'second',
      ),
      onUserInputAccepted: () {},
      onUserMoveBegins: () {},
      routeData: routeData,
    );
    unawaited(
      game.session.runMoves().then((r) => game.result = r, onError: (_) {}),
    );
    await settle(const Duration(milliseconds: 250));

    return game;
  }

  static Future<void> settle([
    Duration duration = const Duration(milliseconds: 60),
  ]) => Future<void>.delayed(duration);

  RouteRules get rules => game.session.rules as RouteRules;

  _NetworkGame get game => this;

  User get me => session.usersList.all.whereType<Player>().single;

  User get opponent => session.usersList.all.whereType<RemotePlayer>().single;

  /// The player names [city], and the server accepts it with [km]
  Future<void> say(String city, {int km = 0}) async {
    session.deliverUserInput(city);
    await settle();
    connection.receive(WordResultMsg(_me, city, WordStatus.accepted, km: km));
    await settle();
  }

  /// The server says that the opponent named [city] for [km]
  Future<void> opponentSays(String city, {int km = 0}) async {
    connection.receive(
      WordResultMsg(_opponentId, city, WordStatus.accepted, km: km),
    );
    await settle();
  }

  Future<void> receive(ServerGameMessage message) async {
    connection.receive(message);
    await settle();
  }

  Future<void> close() => session.cancel();
}

void main() {
  test('match{route} gives a Route config on server authority', () async {
    final game = await _NetworkGame.start();
    addTearDown(game.close);

    expect(game.config.variant, GameVariant.route);
    expect(game.config.serverAuthoritative, isTrue);
    expect(game.rules.trustedKm, isTrue);
  });

  test('the length of the match is the one the server says', () async {
    final game = await _NetworkGame.start(movesPerPlayer: 12);
    addTearDown(game.close);

    expect(game.config.movesPerPlayer, 12);
    expect(game.rules.movesPerPlayer, 12);
    expect(game.rules.state.movesPerPlayer, 12);
  });

  test('a classic match gives a classic config', () async {
    final connection = FakeGameConnection();
    final client = RemoteGameClient(connection, isLocal: false);
    await client.find();

    final config = client.configFor(_match(variant: GameVariant.classic));

    expect(config.variant, GameVariant.classic);
  });

  test('the kilometres come from the words of the server', () async {
    final game = await _NetworkGame.start();
    addTearDown(game.close);

    await game.say('аба');
    await game.opponentSays('ава', km: 634);
    // The server counts 1200 km whatever the coordinates of this device say
    await game.say('ага', km: 1200);

    expect(game.rules.state.km[game.opponent], 634);
    expect(game.rules.state.km[game.me], 1200);
    expect(game.me.score, 1200);
    expect(game.rules.state.legs.map((leg) => leg.km), [0, 634, 1200]);
  });

  test('the skip of the opponent skips its move and the own one', () async {
    final game = await _NetworkGame.start();
    addTearDown(game.close);

    await game.say('аба');
    expect(game.session.usersList.current, same(game.opponent));

    await game.receive(const SkipMsg(_opponentId));

    expect(game.rules.state.legs.last.skipped, isTrue);
    expect(game.rules.state.legs.last.owner, same(game.opponent));
    expect(game.session.usersList.current, same(game.me));

    await game.receive(const SkipMsg(_me));

    expect(game.rules.state.legs.last.skipped, isTrue);
    expect(game.rules.state.legs.last.owner, same(game.me));
    expect(game.session.usersList.current, same(game.opponent));
    expect(game.result, isNull);
  });

  test('a skip that comes before its move waits for it', () async {
    final game = await _NetworkGame.start();
    addTearDown(game.close);

    // The server skipped the opponent while this device still has to take
    // the word of the player before it
    await game.receive(const SkipMsg(_opponentId));
    expect(game.rules.state.movesDone, 0);

    await game.say('аба');

    expect(game.rules.state.legs.map((leg) => leg.skipped), [false, true]);
    expect(game.session.usersList.current, same(game.me));
  });

  group('routeCompleted', () {
    const km = {_me: 9000, _opponentId: 11000};

    Future<_NetworkGame> finish(
      int loser, {
      Map<int, int> kmOfGame = km,
    }) async {
      final game = await _NetworkGame.start();
      await game.say('аба');
      await game.receive(
        GameOver(
          reason: GameOverReason.routeCompleted,
          loser: loser,
          words: 30,
          durationSec: 500,
          km: kmOfGame,
        ),
      );
      await _NetworkGame.settle(const Duration(milliseconds: 200));

      return game;
    }

    test('wins when the opponent lost', () async {
      final game = await finish(_opponentId);

      expect(game.result?.finishType, MoveFinishType.routeCompleted);
      expect(game.result?.matchResult, MatchResult.win);
      expect(game.result?.route?.km[game.me], 9000);
      expect(game.result?.route?.km[game.opponent], 11000);
    });

    test('loses when the player lost, whatever the local score', () async {
      final game = await finish(_me);

      expect(game.result?.matchResult, MatchResult.lose);
    });

    test('is a draw when the loser is 0', () async {
      final game = await finish(
        0,
        kmOfGame: const {_me: 5000, _opponentId: 5000},
      );

      expect(game.result?.matchResult, MatchResult.draw);
      expect(game.result?.route?.km[game.me], 5000);
    });
  });

  test('the game does not end here after the last move', () async {
    final game = await _NetworkGame.start();
    addTearDown(game.close);

    // 30 moves, as the server counts them: the server says the end
    for (var i = 0; i < 15; i++) {
      await game.receive(const SkipMsg(_me));
      await game.receive(const SkipMsg(_opponentId));
    }

    expect(game.rules.isOver, isTrue);
    expect(game.result, isNull);
  });

  group('messages that arrive back to back', () {
    test('a skip followed by the end of the game still counts', () async {
      final game = await _NetworkGame.start();
      addTearDown(game.close);

      // 30 moves and the end of the game, all in one burst
      for (var i = 0; i < 15; i++) {
        game.connection.receive(const SkipMsg(_me));
        game.connection.receive(const SkipMsg(_opponentId));
      }
      game.connection.receive(
        const GameOver(
          reason: GameOverReason.routeCompleted,
          loser: _opponentId,
          words: 30,
          durationSec: 500,
          km: {_me: 9000, _opponentId: 11000},
        ),
      );
      await _NetworkGame.settle(const Duration(milliseconds: 400));

      expect(game.rules.state.movesDone, 30);
      expect(game.result?.finishType, MoveFinishType.routeCompleted);
    });

    test('a word of the opponent followed by the end still counts', () async {
      final game = await _NetworkGame.start(youStart: false);
      addTearDown(game.close);

      game.connection
        ..receive(WordResultMsg(_opponentId, 'аба', WordStatus.accepted, km: 7))
        ..receive(
          const GameOver(
            reason: GameOverReason.routeCompleted,
            loser: 0,
            words: 1,
            durationSec: 5,
            km: {_me: 0, _opponentId: 7},
          ),
        );
      await _NetworkGame.settle(const Duration(milliseconds: 400));

      expect(game.rules.state.movesDone, 1);
      expect(game.result, isNotNull);
    });

    test('an accepted word and two skips are all applied', () async {
      final game = await _NetworkGame.start();
      addTearDown(game.close);
      // The server answers the word with its verdict and the skips of both
      // players at once
      game.connection.onSend = (message) {
        if (message is! WordMsg) return;

        game.connection
          ..receive(WordResultMsg(_me, message.text, WordStatus.accepted))
          ..receive(const SkipMsg(_opponentId))
          ..receive(const SkipMsg(_me));
      };

      game.session.deliverUserInput('аба');
      await _NetworkGame.settle(const Duration(milliseconds: 400));

      expect(game.rules.state.legs.map((leg) => leg.skipped), [
        false,
        true,
        true,
      ]);
      expect(game.session.usersList.current, same(game.opponent));
    });
  });
}
