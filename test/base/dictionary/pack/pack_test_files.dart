import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import '../impl/dictionary_test_files.dart';

/// Builds a `data-N.lpspack` the way `lps-pack` does, with small contents.
/// [files] replace the default ones, a `null` value drops the file;
/// [hashes] replace the manifest hashes by file name.
Uint8List buildPack({
  int version = 82,
  int format = 1,
  Map<String, int>? cities,
  Map<String, Object?> exclusions = const {},
  List<Map<String, Object?>>? countries,
  Object overrides = const [],
  Map<String, List<int>?> files = const {},
  Map<String, String> hashes = const {},
  Map<String, Object?> manifestExtra = const {},
}) {
  final content = <String, List<int>?>{
    'cities.db2': buildDictionaryFile(version, cities ?? {'тестоград': 91}),
    'exclusions.json': utf8.encode(jsonEncode(exclusions)),
    'countries.json': utf8.encode(
      jsonEncode(
        countries ??
            [
              {'id': 91, 'name': 'Абхазия'},
            ],
      ),
    ),
    'overrides.json': utf8.encode(jsonEncode(overrides)),
    'geo.bin': [1, 2, 3],
    ...files,
  };

  final manifest = {
    'format': format,
    'version': version,
    'files': {
      for (final e in content.entries)
        if (e.value != null)
          e.key: hashes[e.key] ?? sha256.convert(e.value!).toString(),
    },
    ...manifestExtra,
  };

  final archive = Archive();
  if (!files.containsKey('manifest.json')) {
    archive.addFile(
      ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode(manifest))),
    );
  }
  for (final e in content.entries) {
    if (e.value != null) archive.addFile(ArchiveFile.bytes(e.key, e.value!));
  }

  return Uint8List.fromList(ZipEncoder().encode(archive));
}
