import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lets_play_cities/base/dictionary/impl/dictionary_factory.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack.dart';

import '../pack/pack_test_files.dart';
import 'dictionary_test_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  late int embeddedVersion;

  File downloaded() => File('${supportDir.path}/data-last.lpspack');

  setUp(() async {
    supportDir = await Directory.systemTemp.createTemp('dictionary_factory');
    fakeApplicationSupportDirectory(supportDir);
    embeddedVersion = await embeddedDictionaryVersion();
    DictionaryFactory.invalidateCache();
  });

  tearDown(() async {
    DictionaryFactory.invalidateCache();
    fakeApplicationSupportDirectory(null);
    await supportDir.delete(recursive: true);
  });

  test('loads the embedded dictionary when nothing was downloaded', () async {
    final dictionary = await DictionaryFactory().createDictionary();

    expect(await DictionaryFactory.latestVersion(), embeddedVersion);
    expect(dictionary.getAll(), hasLength(greaterThan(1000)));
    expect(dictionary.getAll(), contains('москва'));
  });

  test('prefers a downloaded pack with a newer version', () async {
    final version = embeddedVersion + 1;
    await downloaded().writeAsBytes(
      buildPack(version: version, cities: {'тестоград': 91}),
    );

    final dictionary = await DictionaryFactory().createDictionary();

    expect(await DictionaryFactory.latestVersion(), version);
    expect(dictionary.getAll().keys, ['тестоград']);
    expect(dictionary.getCountryCode('тестоград'), 91);
  });

  test(
    'falls back to the embedded dictionary when the pack is damaged',
    () async {
      await downloaded().writeAsBytes(
        buildPack(
          version: embeddedVersion + 1,
          hashes: {'cities.db2': 'ab' * 32},
        ),
      );

      expect(await DictionaryFactory.latestVersion(), embeddedVersion);
      final dictionary = await DictionaryFactory().createDictionary();
      expect(dictionary.getAll(), contains('москва'));
    },
  );

  test('does not verify a pack whose JSON has a wrong shape', () async {
    final file = downloaded();
    await file.writeAsBytes(
      buildPack(version: embeddedVersion + 1, overrides: <String, Object?>{}),
    );

    await expectLater(
      DictionaryFactory.verifyPackFile(file, embeddedVersion + 1),
      throwsA(isA<DictionaryPackException>()),
    );
  });

  test('reloads the dictionary after the cache is invalidated', () async {
    final first = await DictionaryFactory().createDictionary();
    expect(first.getAll(), contains('москва'));

    await downloaded().writeAsBytes(
      buildPack(version: embeddedVersion + 1, cities: {'тестоград': 91}),
    );
    DictionaryFactory.invalidateCache();

    final second = await DictionaryFactory().createDictionary();
    expect(second.getAll().keys, ['тестоград']);
  });

  test(
    'keeps the data of a running game when the cache is invalidated',
    () async {
      final running = await DictionaryFactory().createDictionary();
      final count = running.getAll().length;

      DictionaryFactory.invalidateCache();

      expect(running.getAll(), hasLength(count));
      expect(running.getAll(), contains('москва'));
    },
  );
}
