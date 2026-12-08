import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lets_play_cities/base/dictionary/dictionary_update_period.dart';
import 'package:lets_play_cities/base/dictionary/impl/dictionary_factory.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack.dart';
import 'package:lets_play_cities/base/preferences.dart';
import 'package:lets_play_cities/remote/dictionary_updater.dart';

import '../base/dictionary/impl/dictionary_test_files.dart';
import '../base/dictionary/pack/pack_test_files.dart';

class _FakePrefs implements GamePreferences {
  @override
  DictionaryUpdatePeriod dictionaryUpdatePeriod = DictionaryUpdatePeriod.daily;

  @override
  DateTime lastDictionaryCheckDate = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Answers `/pack` with [meta], or with 404 when it is `null`, and
/// `/pack/<version>.lpspack` with [dictionaryResponse].
class _FakeServer implements HttpClientAdapter {
  final int latestVersion;
  final Map<String, Object?>? meta;
  final ResponseBody Function()? dictionaryResponse;
  final requests = <String>[];

  /// `/pack` answers only when this completes, when it is given
  Completer<void>? packGate;

  _FakeServer(this.latestVersion, this.meta, [this.dictionaryResponse]);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options.path);

    if (options.path == '/pack') await packGate?.future;

    if (options.path == '/pack' && meta != null) {
      return ResponseBody.fromString(
        jsonEncode(meta),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path == '/pack/$latestVersion.lpspack' &&
        dictionaryResponse != null) {
      return dictionaryResponse!();
    }
    return ResponseBody.fromString('', 404);
  }

  @override
  void close({bool force = false}) {}
}

/// A pack of [version] whose only city is [city].
Uint8List _packWith(int version, String city) =>
    buildPack(version: version, cities: {city: 91});

/// Describes [bytes] the way the server does.
Map<String, Object?> _metaOf(int version, List<int> bytes) => {
  'version': version,
  'format': 1,
  'size': bytes.length,
  'sha256': sha256.convert(bytes).toString(),
};

/// Sends [bytes] in four chunks, then fails with [error] if it is given.
ResponseBody _dictionaryBody(List<int> bytes, {Object? error}) {
  final chunk = (bytes.length / 4).ceil();
  Stream<Uint8List> chunks() async* {
    for (var start = 0; start < bytes.length; start += chunk) {
      final end = start + chunk < bytes.length ? start + chunk : bytes.length;
      yield Uint8List.fromList(bytes.sublist(start, end));
    }
    if (error != null) throw error;
  }

  return ResponseBody(chunks(), 200);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  late int embeddedVersion;
  late GamePreferences prefs;
  late Dio http;

  File installed() => File('${supportDir.path}/data-last.lpspack');

  late _FakeServer server;

  /// The server offers [bytes] as dictionary [version]; [body] replaces the
  /// download, [meta] the description of the file.
  void serve(
    int version,
    List<int> bytes, {
    ResponseBody Function()? body,
    Map<String, Object?>? meta,
  }) {
    server = _FakeServer(
      version,
      meta ?? _metaOf(version, bytes),
      body ?? () => _dictionaryBody(bytes),
    );
    http = Dio(BaseOptions(baseUrl: 'https://example.test'))
      ..httpClientAdapter = server;
  }

  /// The server has no dictionary: `GET /dictionary` answers 404.
  void serveNothing() {
    server = _FakeServer(0, null);
    http = Dio(BaseOptions(baseUrl: 'https://example.test'))
      ..httpClientAdapter = server;
  }

  Stream<int> checkForUpdates() =>
      DictionaryUpdater(prefs, http).checkForUpdates();

  Future<List<int>> runUpdate() => checkForUpdates().toList();

  Future<int> installedVersion() async =>
      DictionaryPack.parse(await installed().readAsBytes()).version;

  /// Installs a previously downloaded dictionary one version newer than the
  /// embedded one and returns its bytes.
  Future<List<int>> installPrevious() async {
    final bytes = _packWith(embeddedVersion + 1, 'старгород');
    await installed().writeAsBytes(bytes);
    return bytes;
  }

  Future<void> expectPreviousKept(List<int> previousBytes) async {
    expect(await installedVersion(), embeddedVersion + 1);
    expect(await installed().readAsBytes(), previousBytes);
    expect(supportDir.listSync().map((e) => e.path), hasLength(1));
    final dictionary = await DictionaryFactory().createDictionary();
    expect(dictionary.getAll().keys, ['старгород']);
  }

  setUp(() async {
    supportDir = await Directory.systemTemp.createTemp('dictionary_updater');
    fakeApplicationSupportDirectory(supportDir);
    embeddedVersion = await embeddedDictionaryVersion();
    DictionaryFactory.invalidateCache();
    prefs = _FakePrefs();
  });

  tearDown(() async {
    DictionaryFactory.invalidateCache();
    fakeApplicationSupportDirectory(null);
    await supportDir.delete(recursive: true);
  });

  test('installs a newer dictionary and reports progress up to 100', () async {
    final version = embeddedVersion + 1;
    serve(version, _packWith(version, 'новоград'));

    final progress = await runUpdate();

    expect(progress.first, -1);
    expect(progress.skip(1), everyElement(inInclusiveRange(0, 100)));
    expect(progress.last, 100);
    expect(await installedVersion(), version);
    expect(supportDir.listSync(), hasLength(1)); // no leftovers
    final dictionary = await DictionaryFactory().createDictionary();
    expect(dictionary.getAll().keys, ['новоград']);
  });

  test('concurrent checks make one update', () async {
    final version = embeddedVersion + 1;
    serve(version, _packWith(version, 'новоград'));
    server.packGate = Completer<void>();

    // The second check comes while the first still waits for the server
    final first = runUpdate();
    final second = runUpdate();
    await pumpEventQueue();
    server.packGate!.complete();
    final results = await Future.wait([first, second]);

    expect(server.requests, ['/pack', '/pack/$version.lpspack']);
    for (final progress in results) {
      expect(progress.first, -1);
      expect(progress.last, 100);
    }
    expect(await installedVersion(), version);
    expect(supportDir.listSync(), hasLength(1));
  });

  test('a check after the update has finished is a new one', () async {
    final version = embeddedVersion + 1;
    serve(version, _packWith(version, 'новоград'));
    await runUpdate();

    prefs.lastDictionaryCheckDate = DateTime.fromMillisecondsSinceEpoch(0);

    expect(await runUpdate(), [-1]);
    expect(server.requests.where((r) => r == '/pack'), hasLength(2));
  });

  test('progress reports size', () async {
    final version = embeddedVersion + 1;
    final bytes = _packWith(version, 'новоград');
    serve(version, bytes);

    final progress = await runUpdate();

    // Four chunks of a quarter of the advertised size, the last one shorter
    final chunk = (bytes.length / 4).ceil();
    expect(progress.skip(1).take(5), [
      0,
      for (var i = 1; i <= 4; i++)
        (min(chunk * i, bytes.length) * 100 / bytes.length).round(),
    ]);
  });

  test('404 means no update', () async {
    serveNothing();

    expect(await runUpdate(), [-1]);

    expect(server.requests, ['/pack']);
    expect(await DictionaryFactory.latestVersion(), embeddedVersion);
    expect(supportDir.listSync(), isEmpty);
  });

  test('does not download a dictionary that is not newer', () async {
    serve(embeddedVersion, _packWith(embeddedVersion, 'а'));

    await runUpdate();

    expect(server.requests, ['/pack']);
    expect(supportDir.listSync(), isEmpty);
  });

  test('sha mismatch keeps old dictionary', () async {
    final previous = await installPrevious();
    final version = embeddedVersion + 2;
    final bytes = _packWith(version, 'новоград');
    serve(
      version,
      bytes,
      meta: {
        ..._metaOf(version, bytes),
        'sha256': sha256.convert([1]).toString(),
      },
    );

    await runUpdate();

    await expectPreviousKept(previous);
  });

  test('size mismatch keeps old dictionary', () async {
    final previous = await installPrevious();
    final version = embeddedVersion + 2;
    final bytes = _packWith(version, 'новоград');
    serve(
      version,
      bytes,
      meta: {..._metaOf(version, bytes), 'size': bytes.length + 1},
    );

    await runUpdate();

    await expectPreviousKept(previous);
  });

  test('ignores a pack of a newer format', () async {
    final version = embeddedVersion + 1;
    final bytes = _packWith(version, 'новоград');
    serve(version, bytes, meta: {..._metaOf(version, bytes), 'format': 2});

    expect(await runUpdate(), [-1]);

    expect(server.requests, ['/pack']);
    expect(supportDir.listSync(), isEmpty);
  });

  test('sha mismatch of a file inside the pack keeps old pack', () async {
    final previous = await installPrevious();
    final version = embeddedVersion + 2;
    final bytes = buildPack(
      version: version,
      hashes: {'exclusions.json': 'ab' * 32},
    );
    serve(version, bytes);

    await runUpdate();

    await expectPreviousKept(previous);
  });

  test('a pack of another version than advertised keeps old pack', () async {
    final previous = await installPrevious();
    final version = embeddedVersion + 2;
    final bytes = _packWith(version + 1, 'новоград');
    serve(version, bytes);

    await runUpdate();

    await expectPreviousKept(previous);
  });

  group('the check date', () {
    final never = DateTime.fromMillisecondsSinceEpoch(0);

    test('is not written when the check fails', () async {
      http = Dio(BaseOptions(baseUrl: 'https://example.test'))
        ..httpClientAdapter = _OfflineServer();

      await runUpdate();

      expect(prefs.lastDictionaryCheckDate, never);
    });

    test('is written after a check that finds nothing', () async {
      serveNothing();

      await runUpdate();

      expect(prefs.lastDictionaryCheckDate.isAfter(never), isTrue);
    });

    test('is written after a successful check', () async {
      final version = embeddedVersion + 1;
      serve(version, _packWith(version, 'новоград'));

      await runUpdate();

      expect(prefs.lastDictionaryCheckDate.isAfter(never), isTrue);
    });

    test('a failed check does not burn the update window', () async {
      http = Dio(BaseOptions(baseUrl: 'https://example.test'))
        ..httpClientAdapter = _OfflineServer();
      await runUpdate();
      serveNothing();

      expect(await runUpdate(), [-1]);
    });
  });

  group('keeps the installed dictionary when', () {
    late List<int> previous;
    late List<int> next;

    setUp(() async {
      previous = await installPrevious();
      next = _packWith(embeddedVersion + 2, 'новоград');
    });

    test('the dictionary file is missing on the server', () async {
      serve(
        embeddedVersion + 2,
        next,
        body: () => ResponseBody.fromString('', 404),
      );

      await runUpdate();

      await expectPreviousKept(previous);
    });

    test('the connection breaks during the download', () async {
      serve(
        embeddedVersion + 2,
        next,
        body: () => _dictionaryBody(
          next.sublist(0, next.length ~/ 2),
          error: const SocketException('Connection reset'),
        ),
      );

      await runUpdate();

      await expectPreviousKept(previous);
    });

    test('the download ends early', () async {
      serve(
        embeddedVersion + 2,
        next,
        body: () => _dictionaryBody(next.sublist(0, next.length - 3)),
      );

      await runUpdate();

      await expectPreviousKept(previous);
    });

    test('the update is cancelled during the download', () async {
      serve(embeddedVersion + 2, next);

      final cancelled = Completer<void>();
      late StreamSubscription<int> subscription;
      subscription = checkForUpdates().listen((percent) {
        // Past 0 a part of the dictionary is already written to disk.
        if (percent > 0) cancelled.complete(subscription.cancel());
      });
      await cancelled.future;

      await expectPreviousKept(previous);
    });

    test(
      'one listener cancels while another takes the update to 100',
      () async {
        serve(embeddedVersion + 2, next);

        final first = checkForUpdates().listen(null);
        final second = checkForUpdates().toList();
        await pumpEventQueue();
        await first.cancel();
        final progress = await second;

        expect(progress.last, 100);
        expect(await installedVersion(), embeddedVersion + 2);
        expect(supportDir.listSync(), hasLength(1));
      },
    );

    test('a check after every listener cancelled makes a new update', () async {
      serve(embeddedVersion + 2, next);

      final written = Completer<void>();
      final subscription = checkForUpdates().listen((percent) {
        if (percent > 0 && !written.isCompleted) written.complete();
      });
      await written.future;
      await subscription.cancel();
      expect(File('${installed().path}.download').existsSync(), isFalse);

      prefs.lastDictionaryCheckDate = DateTime.fromMillisecondsSinceEpoch(0);
      final progress = await runUpdate();

      expect(progress.last, 100);
      expect(await installedVersion(), embeddedVersion + 2);
    });

    test(
      'a download that starts while the cancelled one stops stays',
      () async {
        final half = next.length ~/ 2;
        final gate = Completer<void>();
        var downloads = 0;
        Stream<Uint8List> body() async* {
          if (++downloads == 1) {
            yield Uint8List.fromList(next.sublist(0, half));
            await gate.future;
            yield Uint8List.fromList(next.sublist(half));
            await Completer<void>().future;
          } else {
            yield Uint8List.fromList(next);
          }
        }

        serve(embeddedVersion + 2, next, body: () => ResponseBody(body(), 200));

        final subscription = checkForUpdates().listen(null);
        await _waitForLength(File('${installed().path}.download'), half);
        final cancelled = subscription.cancel();
        prefs.lastDictionaryCheckDate = DateTime.fromMillisecondsSinceEpoch(0);
        final second = runUpdate();
        await pumpEventQueue();
        gate.complete();
        await cancelled.timeout(const Duration(seconds: 5));
        final progress = await second.timeout(const Duration(seconds: 5));

        expect(progress.last, 100);
        expect(await installedVersion(), embeddedVersion + 2);
      },
    );

    test(
      'the update of unknown size is cancelled during the download',
      () async {
        final half = next.length ~/ 2;
        final gate = Completer<void>();
        Stream<Uint8List> body() async* {
          yield Uint8List.fromList(next.sublist(0, half));
          await gate.future;
          yield Uint8List.fromList(next.sublist(half));
          // The body never ends, so the update can stop only at a chunk.
          await Completer<void>().future;
        }

        serve(embeddedVersion + 2, next, body: () => ResponseBody(body(), 200));

        final subscription = checkForUpdates().listen(null);
        // Once the first chunk is on disk the update is waiting for the next.
        await _waitForLength(File('${installed().path}.download'), half);
        final cancelled = subscription.cancel();
        gate.complete();
        await cancelled.timeout(const Duration(seconds: 5));

        await expectPreviousKept(previous);
      },
    );
  });
}

/// Fails every request as if the network were down.
class _OfflineServer implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => throw const SocketException('Network is unreachable');

  @override
  void close({bool force = false}) {}
}

/// Waits until [file] holds [length] bytes.
Future<void> _waitForLength(File file, int length) async {
  for (var i = 0; i < 500; i++) {
    if (file.existsSync() && file.lengthSync() == length) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('${file.path} never reached $length bytes');
}
