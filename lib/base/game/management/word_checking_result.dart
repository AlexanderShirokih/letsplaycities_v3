import 'package:lets_play_cities/base/data.dart';
import 'package:lets_play_cities/base/game/management.dart';
import 'package:lets_play_cities/base/users.dart';
import 'package:meta/meta.dart';

/// Marker class for throwing any exceptions on word checks
class WordCheckingException implements Exception {
  final String description;

  const WordCheckingException(this.description);
}

/// Thrown when word sent on the wrong move
class WrongMoveException extends WordCheckingException {
  const WrongMoveException() : super('Wrong move!');
}

/// [WordCheckingResult] describes states when [User] should
/// return after receiving input from keyboard.
@sealed
@immutable
class WordCheckingResult extends GameEvent {
  bool isDescriptiveError() => true;

  bool isSuccessful() => false;

  const WordCheckingResult();

  /// Creates word checking result from [WordResult] enum state.
  /// [validLetter] is the letter that [WordResult.wrongLetter] asks for.
  factory WordCheckingResult.of(
    WordResult result,
    User owner,
    String word, {
    String validLetter = '',
    int? km,
  }) {
    switch (result) {
      case WordResult.accepted:
        return Accepted(word, owner, km: km);
      case WordResult.received:
        return Error(
          WordCheckingException(
            'WordResult.received is unexpected in this case',
          ),
        );
      case WordResult.already:
        return AlreadyUsed(word);
      case WordResult.noWord:
        return NotFound(word);
      case WordResult.wrongMove:
        return Error(WrongMoveException());
      case WordResult.wrongLetter:
        return WrongLetter(validLetter);
      case WordResult.unknown:
        return Error(WordCheckingException('Unknown word result!'));
    }
  }
}

/// Used when input [word] has already used.
class AlreadyUsed extends WordCheckingResult {
  final String word;

  const AlreadyUsed(this.word);
}

/// Used when input word starts with different letter then [validLetter].
class WrongLetter extends WordCheckingResult {
  final String validLetter;

  const WrongLetter(this.validLetter);
}

/// Used when input city is an exclusion and can't be applied.
class Exclusion extends WordCheckingResult {
  final String description;

  const Exclusion(this.description);
}

/// Used after state [NotFound] and contains available corrections for current input
class Corrections extends WordCheckingResult {
  final Set<String> corrections;

  const Corrections(this.corrections);

  @override
  bool isDescriptiveError() => false;
}

/// Used when no corrections available.
class NotFound extends WordCheckingResult {
  final String word;

  const NotFound(this.word);
}

/// Used when input [word] can applied without any corrections.
class Accepted extends WordCheckingResult {
  /// Event producer
  final User owner;

  final String word;

  final CityStatus? status;

  final int? countryCode;

  /// The kilometres the server of a Route game counted for the word, `null`
  /// when none did
  final int? km;

  @override
  bool isDescriptiveError() => false;

  /// Returns `true` if it approved and accepted word result
  @override
  bool isSuccessful() => status == CityStatus.ok;

  const Accepted(
    this.word,
    this.owner, {
    this.status,
    this.countryCode,
    this.km,
  });

  /// Creates deep copy of object and allows to set some fields
  Accepted clone({CityStatus? status, int? countryCode, int? km}) => Accepted(
    word,
    owner,
    status: status ?? this.status,
    countryCode: countryCode ?? this.countryCode,
    km: km ?? this.km,
  );
}

/// Used when error happens during word processing
class Error extends WordCheckingResult {
  final Exception exception;

  const Error(this.exception);
}
