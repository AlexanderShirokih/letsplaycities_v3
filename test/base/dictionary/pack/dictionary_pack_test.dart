import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack.dart';

import 'pack_test_files.dart';

void main() {
  test('reads the version and the files', () {
    final pack = DictionaryPack.parse(buildPack(version: 90));

    expect(pack.version, 90);
    expect(pack.format, 1);
    expect(pack.json(DictionaryPack.countriesFile), [
      {'id': 91, 'name': 'Абхазия'},
    ]);
    expect(pack.file(DictionaryPack.geoFile), isNotEmpty);
  });

  test('accepts a pack with files the client does not know', () {
    final pack = DictionaryPack.parse(
      buildPack(files: {'future.bin': utf8.encode('x')}),
    );

    expect(pack.version, 82);
  });

  test('does not accept locales that are not a regular expression', () {
    final pack = DictionaryPack.parse(
      buildPack(
        overrides: [
          {
            'target': 91,
            'locales': ['('],
            'cities': ['сухум'],
          },
        ],
      ),
    );

    expect(pack.validateSchemas, throwsA(isA<DictionaryPackException>()));
  });

  group('rejects a pack', () {
    void rejected(String description, Uint8List bytes, [String? message]) {
      test(description, () {
        expect(
          () => DictionaryPack.parse(bytes),
          throwsA(
            isA<DictionaryPackException>().having(
              (e) => e.message,
              'message',
              contains(message ?? ''),
            ),
          ),
        );
      });
    }

    rejected('that is not a zip', Uint8List.fromList([1, 2, 3, 4]));
    rejected('without a manifest', buildPack(files: {'manifest.json': null}));
    rejected(
      'with a file missing',
      buildPack(files: {'geo.bin': null}),
      'geo.bin',
    );
    rejected(
      'with a wrong hash',
      buildPack(hashes: {'exclusions.json': 'ab' * 32}),
      'exclusions.json',
    );
  });

  test('flags a format newer than supported', () {
    expect(
      () => DictionaryPack.parse(buildPack(format: 2)),
      throwsA(
        isA<DictionaryPackException>().having(
          (e) => e.unsupportedFormat,
          'unsupportedFormat',
          isTrue,
        ),
      ),
    );
  });
}
