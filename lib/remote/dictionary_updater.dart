import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:lets_play_cities/base/dictionary/dictionary_update_period.dart';
import 'package:lets_play_cities/base/dictionary/impl/dictionary_factory.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack_store.dart';
import 'package:lets_play_cities/base/preferences.dart';
import 'package:lets_play_cities/remote/exceptions.dart';

/// [DictionaryUpdater] is responsible for checking dictionary pack updates and
/// downloading them
class DictionaryUpdater {
  final GamePreferences _prefs;
  final Dio _http;

  /// [_http] fetches from the game server, so its base URL must point there.
  DictionaryUpdater(this._prefs, this._http);

  /// Checks for dictionary pack updates on game server and downloads it.
  /// If updates disabled or not available no events will be emmited.
  /// When starts fetching update first emits `-1`  value to indicate
  /// fetching update starts. Emits downloading percents from 0 to 100;
  /// when the server does not report the file size only 0 and 100 are emitted.
  Stream<int> checkForUpdates() {
    final updatePeriod = _prefs.dictionaryUpdatePeriod.asDuration();
    final nextUpdateDate = _prefs.lastDictionaryCheckDate.add(updatePeriod);
    final now = DateTime.now();

    if (updatePeriod == Duration.zero || now.isBefore(nextUpdateDate)) {
      return Stream.empty();
    }

    return _shared(now)
        .handleError(
          (_) {}, // Eat SocketExceptions
          test: (error) => error is RemoteException,
        )
        // Repeats are dropped here, not inside [_fetchUpdates]: a cancelled
        // generator stops only at its next `yield`, so every chunk has to
        // reach one.
        .distinct();
  }

  /// The update that runs in this process, `null` while none does
  static _RunningUpdate? _running;

  /// Every check that comes while an update runs listens to that one: two
  /// downloads would write the same temporary file. The update stops when the
  /// last of its listeners cancels.
  Stream<int> _shared(DateTime checkTime) => Stream<int>.multi((listener) {
    var update = _running;

    if (update == null) {
      final started = update = _running = _RunningUpdate();
      started.listeners.add(listener);
      started.source = _fetchUpdates(checkTime).listen(
        (percent) {
          started.last = percent;
          for (final each in started.listeners.toList()) {
            each.addSync(percent);
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          for (final each in started.listeners.toList()) {
            each.addErrorSync(error, stackTrace);
          }
        },
        onDone: () {
          if (_running == started) _running = null;
          for (final each in started.listeners.toList()) {
            each.closeSync();
          }
        },
      );
    } else {
      update.listeners.add(listener);
      final last = update.last;
      if (last != null) listener.addSync(last);
    }

    final joined = update;
    listener.onCancel = () async {
      joined.listeners.remove(listener);
      if (joined.listeners.isNotEmpty) return;

      if (_running == joined) _running = null;

      // A generator stops, and deletes its leftovers, only after the
      // cancel: an update that begins before would lose its file.
      final stopping = joined.source?.cancel() ?? Future<void>.value();
      final previous = _stopping;
      final stopped = _stopping = Future.wait([stopping, ?previous])
          .then((_) {});
      try {
        await stopped;
      } finally {
        if (identical(_stopping, stopped)) _stopping = null;
      }
    };
  });

  /// The cancelled updates that have not stopped yet
  static Future<void>? _stopping;

  Stream<int> _fetchUpdates(DateTime checkTime) async* {
    yield -1; // Begin fetching updates

    await _stopping;

    final currentVersion = await DictionaryFactory.latestVersion();
    final latest = await _fetchLatestPack().timeout(
      Duration(seconds: 5),
      onTimeout: () =>
          throw RemoteException('Dictionary version fetch timeout'),
    );

    // The check has succeeded, even if there is nothing to download. A failed
    // check leaves the date alone, so the next start tries again.
    _prefs.lastDictionaryCheckDate = checkTime;

    if (latest == null || currentVersion >= latest.version) return;

    final packFile = await DictionaryPackStore.downloadedFile;
    final downloadFile = File('${packFile.path}.download');

    // The installed pack is replaced only after the new one is fully
    // downloaded and verified, so a failed or cancelled update keeps it.
    try {
      // Not `yield*`: it passes a download error on and then carries on,
      // which would install the incomplete file.
      await for (final percent in _loadDictionaryData(downloadFile, latest)) {
        yield percent;
      }

      await DictionaryFactory.verifyPackFile(downloadFile, latest.version);
      await _install(downloadFile, packFile);
    } catch (e) {
      throw RemoteException('Database updating failed: $e');
    } finally {
      await _deleteLeftover(downloadFile);
    }
  }

  /// Downloads the dictionary described by [latest] into [output] and checks
  /// its size and SHA-256. Progress is counted against `latest.size`.
  Stream<int> _loadDictionaryData(File output, _DictionaryInfo latest) async* {
    final response = await _http.get(
      '/pack/${latest.version}.lpspack',
      options: Options(responseType: ResponseType.stream),
    );

    var done = 0;
    yield 0;

    await output.parent.create(recursive: true);
    final sink = output.openWrite();
    final digest = _DigestCatcher();
    final hash = sha256.startChunkedConversion(digest);

    try {
      await for (final List<int> portion in response.data.stream) {
        done += portion.length;
        sink.add(portion);
        hash.add(portion);
        // Every chunk yields, so a cancelled update stops at the next chunk.
        yield latest.size > 0
            ? (done * 100 / latest.size).round().clamp(0, 100)
            : 0;
      }
    } finally {
      await sink.close();
    }

    hash.close();

    if (done != latest.size) {
      throw RemoteException('Pack size is $done, expected ${latest.size}');
    }
    if (digest.value.toString() != latest.sha256) {
      throw RemoteException('Pack SHA-256 does not match');
    }

    yield 100;
  }

  /// Moves [downloadFile] over [packFile]. The rename replaces the old pack in
  /// one step, so an interruption leaves either the old pack or the new one.
  Future<void> _install(File downloadFile, File packFile) async {
    await downloadFile.rename(packFile.path);

    // Clear currently loaded cache
    DictionaryFactory.invalidateCache();
  }

  Future<void> _deleteLeftover(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // The next download overwrites it
    }
  }

  /// Reads the description of the newest pack on the server, `null` when the
  /// server has none (an old server without `/pack`) or the pack is of a format
  /// this client does not understand.
  Future<_DictionaryInfo?> _fetchLatestPack() async {
    try {
      final response = await _http.get('/pack');
      final data = response.data;

      final format = data['format'] as int;
      if (format > DictionaryPack.supportedFormat) return null;

      return _DictionaryInfo(
        data['version'] as int,
        data['size'] as int,
        (data['sha256'] as String).toLowerCase(),
      );
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;

      throw FetchingException(
        'Dictionary version fetch error: ${e.error}',
        e.requestOptions.uri,
      );
    } on TypeError catch (e) {
      throw RemoteException('Dictionary description is invalid: $e');
    }
  }
}

/// An update that checks of the process share
class _RunningUpdate {
  final listeners = <MultiStreamController<int>>[];
  StreamSubscription<int>? source;

  /// The last progress, for a check that joins later
  int? last;
}

/// Version, size and SHA-256 of a pack file on the server.
class _DictionaryInfo {
  final int version;
  final int size;
  final String sha256;

  const _DictionaryInfo(this.version, this.size, this.sha256);
}

/// Keeps the digest that a chunked hash conversion ends with.
class _DigestCatcher implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
