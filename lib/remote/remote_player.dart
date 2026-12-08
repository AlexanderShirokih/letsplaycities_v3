import 'dart:async';

import 'package:lets_play_cities/base/game/combo/combo_system.dart';
import 'package:lets_play_cities/base/users.dart';
import 'package:lets_play_cities/remote/account.dart';
import 'package:lets_play_cities/remote/client/remote_game_client.dart';

/// The user by the other side: its moves are the words that the server
/// accepted from it
class RemotePlayer extends User {
  final RemoteGame _game;

  RemotePlayer(AdvancedAccountInfo accountInfo, this._game)
    : super(
        comboSystem: ComboSystem(canUseQuickTime: true),
        accountInfo: accountInfo,
        isTrusted: true,
      );

  /// The kilometres the server counted for the word of the last move, `null`
  /// when it counted none
  int? lastWordKm;

  @override
  Future<String> onCreateWord(String firstChar) async {
    final next = await _game.nextOpponentWord();
    lastWordKm = next.km;

    return next.word;
  }

  /// Leaves the game unless it is over; the shared connection stays open
  @override
  Future<void> close() async {
    await _game.quit();
    await super.close();
  }
}
