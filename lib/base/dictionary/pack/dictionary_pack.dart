import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

/// A pack that cannot be used: damaged, incomplete or from the future.
class DictionaryPackException implements Exception {
  final String message;

  /// `true` when the pack is intact but its `format` is newer than
  /// [DictionaryPack.supportedFormat]
  final bool unsupportedFormat;

  const DictionaryPackException(this.message, {this.unsupportedFormat = false});

  @override
  String toString() => 'DictionaryPackException: $message';
}

/// Contents of `data-N.lpspack`: the dictionary together with the exclusions,
/// countries, country overrides and city coordinates that belong to it.
class DictionaryPack {
  /// The newest pack format this client understands
  static const supportedFormat = 1;

  static const citiesFile = 'cities.db2';
  static const exclusionsFile = 'exclusions.json';
  static const countriesFile = 'countries.json';
  static const overridesFile = 'overrides.json';
  static const geoFile = 'geo.bin';
  static const _manifestFile = 'manifest.json';

  static const _requiredFiles = [
    citiesFile,
    exclusionsFile,
    countriesFile,
    overridesFile,
    geoFile,
  ];

  final int version;
  final int format;
  final Map<String, Uint8List> _files;

  const DictionaryPack._(this.version, this.format, this._files);

  /// Unpacks [bytes] and checks the manifest and the SHA-256 of every file.
  ///
  /// Throws [DictionaryPackException] if the pack cannot be used.
  factory DictionaryPack.parse(Uint8List bytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      throw DictionaryPackException('Not a zip archive: $e');
    }

    final contents = <String, Uint8List>{
      for (final file in archive)
        if (file.isFile) file.name: file.readBytes() ?? Uint8List(0),
    };

    final manifestBytes = contents[_manifestFile];
    if (manifestBytes == null) {
      throw const DictionaryPackException('manifest.json is missing');
    }

    final Object? manifest;
    try {
      manifest = jsonDecode(utf8.decode(manifestBytes));
    } on FormatException catch (e) {
      throw DictionaryPackException('manifest.json is invalid: $e');
    }

    final format = manifest is Map ? manifest['format'] : null;
    final version = manifest is Map ? manifest['version'] : null;
    final hashes = manifest is Map ? manifest['files'] : null;

    if (format is! int || version is! int || hashes is! Map) {
      throw const DictionaryPackException('manifest.json is malformed');
    }
    if (format > supportedFormat) {
      throw DictionaryPackException(
        'Pack format $format is newer than $supportedFormat',
        unsupportedFormat: true,
      );
    }

    final files = <String, Uint8List>{};

    for (final name in _requiredFiles) {
      final expected = hashes[name];
      final data = contents[name];

      if (expected is! String || data == null) {
        throw DictionaryPackException('$name is missing');
      }
      if (sha256.convert(data).toString() != expected.toLowerCase()) {
        throw DictionaryPackException('$name does not match its SHA-256');
      }

      files[name] = data;
    }

    return DictionaryPack._(version, format, files);
  }

  /// Checks that the JSON files have the shape their readers rely on, so a
  /// pack that passes cannot fail later when a game reads it.
  ///
  /// Throws [DictionaryPackException] otherwise.
  void validateSchemas() {
    try {
      if (json(exclusionsFile) is! Map) {
        throw const FormatException('exclusions is not an object');
      }

      for (final entry in (json(countriesFile) as List<dynamic>)) {
        final country = entry as Map<String, dynamic>;
        country['name'] as String;
        country['id'] as int;
      }

      for (final entry in (json(overridesFile) as List<dynamic>)) {
        final group = entry as Map<String, dynamic>;
        group['target'] as int;
        final locales = (group['locales'] as List<dynamic>).cast<String>();
        // The reader joins them into one expression
        RegExp('(${locales.join('|')})');
        (group['cities'] as List<dynamic>).cast<String>().toList();
      }
    } on FormatException catch (e) {
      throw DictionaryPackException('JSON files are malformed: $e');
    } on TypeError catch (e) {
      throw DictionaryPackException('JSON files are malformed: $e');
    }
  }

  /// Raw content of the pack file [name], one of the `*File` constants
  Uint8List file(String name) => _files[name]!;

  /// Content of the pack file [name] as UTF-8 text
  String text(String name) => utf8.decode(file(name));

  /// Content of the pack file [name] as decoded JSON
  Object? json(String name) => jsonDecode(text(name));
}
