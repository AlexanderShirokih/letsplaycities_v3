import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack_store.dart';

import '../impl/dictionary_test_files.dart';
import 'pack_test_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  late int embeddedVersion;

  File downloaded() => File('${supportDir.path}/data-last.lpspack');

  setUp(() async {
    supportDir = await Directory.systemTemp.createTemp('pack_store');
    fakeApplicationSupportDirectory(supportDir);
    embeddedVersion = await embeddedDictionaryVersion();
    DictionaryPackStore.invalidateCache();
  });

  tearDown(() async {
    DictionaryPackStore.invalidateCache();
    fakeApplicationSupportDirectory(null);
    await supportDir.delete(recursive: true);
  });

  test('uses the bundled pack when nothing was downloaded', () async {
    final pack = await DictionaryPackStore.selected();

    expect(pack.version, embeddedVersion);
  });

  test('prefers a downloaded pack with a newer version', () async {
    await downloaded().writeAsBytes(buildPack(version: embeddedVersion + 1));

    expect((await DictionaryPackStore.selected()).version, embeddedVersion + 1);
  });

  test('keeps the bundled pack when the downloaded one is not newer', () async {
    await downloaded().writeAsBytes(buildPack(version: embeddedVersion));

    final pack = await DictionaryPackStore.selected();

    expect(pack.version, embeddedVersion);
    // The test pack has a single city
    expect(pack.file('cities.db2').length, greaterThan(1000));
  });

  test('ignores and removes a damaged downloaded pack', () async {
    await downloaded().writeAsBytes([1, 2, 3]);

    expect((await DictionaryPackStore.selected()).version, embeddedVersion);
    expect(downloaded().existsSync(), isFalse);
  });

  test('ignores and removes a pack whose JSON has a wrong shape', () async {
    await downloaded().writeAsBytes(
      buildPack(version: embeddedVersion + 1, overrides: <String, Object?>{}),
    );

    expect((await DictionaryPackStore.selected()).version, embeddedVersion);
    expect(downloaded().existsSync(), isFalse);
  });

  test('ignores a downloaded pack with a newer format and keeps it', () async {
    await downloaded().writeAsBytes(
      buildPack(version: embeddedVersion + 1, format: 2),
    );

    expect((await DictionaryPackStore.selected()).version, embeddedVersion);
    expect(downloaded().existsSync(), isTrue);
  });

  test('removes the dictionary files of the previous app version', () async {
    final legacy = [
      File('${supportDir.path}/data-last.db2'),
      File('${supportDir.path}/data-last.db2.meta'),
    ];
    for (final file in legacy) {
      await file.writeAsString('x');
    }

    await DictionaryPackStore.selected();

    expect(legacy.any((f) => f.existsSync()), isFalse);
  });

  test('reads the pack once per process', () async {
    final first = await DictionaryPackStore.selected();
    await downloaded().writeAsBytes(buildPack(version: embeddedVersion + 1));

    expect(await DictionaryPackStore.selected(), same(first));

    DictionaryPackStore.invalidateCache();
    expect((await DictionaryPackStore.selected()).version, embeddedVersion + 1);
  });
}
