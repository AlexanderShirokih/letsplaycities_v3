import 'dart:io';
import 'dart:typed_data';

import 'package:lets_play_cities/base/dictionary.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack_store.dart';
import 'package:lets_play_cities/base/geo/geo_index.dart';

import '../../exceptions.dart';
import 'dictionary_impl.dart';

/// Factory class for creating and loading [DictionaryService] instance from
/// the pack chosen by [DictionaryPackStore]
class DictionaryFactory {
  static _Dictionary? _cachedDictionary;

  /// Resets saved dictionary instance and the chosen pack, so the next load
  /// reads the pack files again
  static void invalidateCache() {
    _dropDictionary();
    DictionaryPackStore.invalidateCache();
  }

  /// Returns version code of currently chosen dictionary
  static Future<int> latestVersion() =>
      DictionaryPackStore.selected().then((pack) => pack.version);

  /// Completes with the pack in [file] unless it is damaged, does not hold a
  /// complete dictionary, coordinates and well-formed JSON files, or is not of [expectedVersion].
  static Future<DictionaryPack> verifyPackFile(
    File file,
    int expectedVersion,
  ) async {
    final pack = await DictionaryPackStore.readFile(file);

    if (pack.version != expectedVersion) {
      throw DictionaryPackException(
        'Pack version ${pack.version} does not match $expectedVersion',
      );
    }

    pack.validateSchemas();

    final dictionary = _DictionaryParser().parseDictionary(
      _bytesOf(pack, DictionaryPack.citiesFile),
      pack.version,
    );
    GeoIndex.parse(
      _bytesOf(pack, DictionaryPack.geoFile),
      dictionary.data.keys.toList(),
      pack.version,
    );

    return pack;
  }

  static ByteData _bytesOf(DictionaryPack pack, String name) =>
      ByteData.sublistView(pack.file(name));

  /// Loads the dictionary of [pack], the chosen one when it is not given. The
  /// instance is cached, so the pack is parsed once per process and version.
  Future<DictionaryService> createDictionary({DictionaryPack? pack}) async {
    pack ??= await DictionaryPackStore.selected();
    final cached = _cachedDictionary;

    if (cached != null && cached.version == pack.version) {
      return DictionaryServiceImpl(cached.reset().data);
    }

    _dropDictionary();
    final dictionary = _DictionaryParser().parseDictionary(
      _bytesOf(pack, DictionaryPack.citiesFile),
      pack.version,
    );

    return DictionaryServiceImpl((_cachedDictionary = dictionary).data);
  }

  /// Loads the dictionary and coordinates of [pack], the chosen one when it is
  /// not given, as an instance of its own, bypassing the cache. [names] are in the record order of the
  /// dictionary file.
  static Future<
    ({
      DictionaryService dictionary,
      List<String> names,
      int version,
      ByteData geo,
    })
  >
  loadSelected({DictionaryPack? pack}) async {
    pack ??= await DictionaryPackStore.selected();
    final dict = _DictionaryParser().parseDictionary(
      _bytesOf(pack, DictionaryPack.citiesFile),
      pack.version,
    );

    return (
      dictionary: DictionaryServiceImpl(dict.data),
      names: dict.data.keys.toList(),
      version: pack.version,
      geo: _bytesOf(pack, DictionaryPack.geoFile),
    );
  }

  static void _dropDictionary() {
    // Only the reference goes: a running game keeps the data it started with
    _cachedDictionary = null;
  }
}

/// Parses the dictionary file of a pack
class _DictionaryParser with _DictionaryParserMixin {}

/// Contains common methods for dictionary parsing
mixin _DictionaryParserMixin {
  _Dictionary parseDictionary(ByteData data, int expectedVersion) {
    final magic = data.getUint16(0);
    final settings = data.getUint16(2);
    final version = data.getUint32(4);
    final count = data.getUint32(8);

    if (version != expectedVersion) {
      throw DictionaryException(
        "Actual dictionary version $version doesn't match with excepted version $expectedVersion",
        -1,
      );
    }
    if (magic != 0xFED0) throw DictionaryException('Invalid file header', -1);
    if (settings != 0x01) {
      throw DictionaryException('Unsupported settings value: $settings', -1);
    }
    return _Dictionary(_parseData(data, count, 12), version);
  }

  // Code point of cyrillic 'a' char + decoding offset
  static const base = 0x0430 - 127;

  Iterable<int> _decodeChars(ByteData data, int offset, int length) sync* {
    for (var i = 0; i < length; i++) {
      final char = data.getUint8(offset + i);
      yield char < 127 ? char : char + base;
    }
  }

  Map<String, CityProperties> _parseData(ByteData data, int count, int offset) {
    // Literal map keeps insertion order, which geodata relies on
    final mapData = <String, CityProperties>{};

    for (var i = 0; i < count + 1; i++) {
      try {
        final length = data.getUint8(offset);
        final meta = data.getUint32(offset);
        offset += 4;

        final name = String.fromCharCodes(_decodeChars(data, offset, length));

        offset += length;

        if (i == count) {
          if (int.parse(name.substring(0, name.length - 6)) != count) {
            throw DictionaryException('File checking failed!', i);
          }
        } else {
          mapData[name] = CityProperties.fromBitmask(meta);
        }
      } catch (e) {
        throw DictionaryException('Unknown error: $e', i);
      }
    }

    return mapData;
  }
}

class _Dictionary {
  final Map<String, CityProperties> data;
  final int version;

  const _Dictionary(this.data, this.version);

  _Dictionary reset() {
    for (final prop in data.values) {
      prop.reset();
    }
    return this;
  }
}
