import 'package:clock/clock.dart';
import 'package:lets_play_cities/base/data.dart';
import 'package:lets_play_cities/base/dictionary.dart';
import 'package:lets_play_cities/base/dictionary/countrycode_overrides.dart';
import 'package:lets_play_cities/base/game/combo.dart';
import 'package:lets_play_cities/base/game/handlers.dart';
import 'package:lets_play_cities/base/game/management.dart';
import 'package:lets_play_cities/base/game/player/player.dart';
import 'package:lets_play_cities/base/game/rules/match_rules.dart';

/// Callback hook used to notify UI that word is accepted and input fields
/// can be cleared.
typedef OnUserInputAccepted = void Function();

/// Callback hook used to notify UI that *player* move begins
typedef OnUserMoveBegins = void Function();

/// Intercepts [Accepted] words, commits them to the database
/// and attaches country codes.
class Endpoint extends EventHandler {
  /// Decides what an accepted word brings
  final MatchRules _rules;

  final DictionaryService _dictionaryService;

  final CountryCodeOverrides _codeOverrides;

  final OnUserInputAccepted _onUserInputAccepted;

  final OnUserMoveBegins _onUserMoveBegins;

  /// Reset by every [OnFirstCharChanged]; a word accepted before the first
  /// one is timed from the creation of this handler.
  DateTime _currentUserStartTime = clock.now();

  Endpoint(
    this._dictionaryService,
    this._codeOverrides,
    this._onUserInputAccepted,
    this._onUserMoveBegins,
    this._rules,
  );

  @override
  Stream<GameEvent> process(GameEvent event) async* {
    if (event is OnFirstCharChanged) {
      _currentUserStartTime = clock.now();
    }

    if (event is OnUserSwitchedEvent) {
      if (event.nextUser is Player) {
        _onUserMoveBegins();
      }
    }

    // The half-typed word of a timed out player must not stay for the next one
    if (event is MoveSkipped && event.owner is Player) {
      _onUserInputAccepted();
    }

    if (event is Accepted) {
      _dictionaryService.markUsed(event.word);

      final countryCode =
          _codeOverrides.findOverride(event.word) ??
          _dictionaryService.getCountryCode(event.word);

      final comboSystem = event.owner.comboSystem;
      final deltaTime = clock
          .now()
          .difference(_currentUserStartTime)
          .inMilliseconds;

      // Done before the yield: the move loop stops listening at the first
      // accepted word, so nothing after the yield would run
      if (event.owner is Player) _onUserInputAccepted();

      comboSystem.addCity(
        CityComboInfo.fromMoveParams(deltaTime, event.word, countryCode),
      );

      _rules.onAccepted(
        event.owner,
        event.word,
        countryCode,
        deltaTime,
        comboSystem.activeCombos.map(
          (key, value) => MapEntry<int, int>(key.index, value),
        ),
        km: event.km,
      );

      yield event.clone(status: CityStatus.ok, countryCode: countryCode);
    } else {
      yield event;
    }
  }
}
