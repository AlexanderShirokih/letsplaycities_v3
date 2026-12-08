import 'dart:developer' as developer;

import 'package:dio/dio.dart';
import 'package:get_it/get_it.dart';
import 'package:lets_play_cities/base/preferences.dart';
import 'package:lets_play_cities/remote/dictionary_updater.dart';

/// Looks for a newer dictionary pack on the main server, so that the game
/// that follows plays on it. An update is optional: whatever goes wrong in
/// it, the games go on with the pack they have. Never throws.
///
/// [custom] replaces the check of the app, for tests.
Future<void> checkDictionaryInBackground([
  Future<void> Function()? custom,
]) async {
  try {
    if (custom != null) return await custom();

    final getIt = GetIt.instance;
    if (!getIt.isRegistered<Dio>()) return;

    await DictionaryUpdater(
      getIt.get<GamePreferences>(),
      getIt.get<Dio>(),
    ).checkForUpdates().drain<void>();
  } catch (e, s) {
    developer.log(
      'Dictionary update failed: $e',
      name: 'checkDictionaryInBackground',
      stackTrace: s,
    );
  }
}
