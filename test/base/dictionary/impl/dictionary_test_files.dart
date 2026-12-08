import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack.dart';

const _pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

/// Makes `getApplicationSupportDirectory()` return [directory].
/// Pass `null` to remove the fake.
void fakeApplicationSupportDirectory(Directory? directory) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        _pathProviderChannel,
        directory == null ? null : (_) async => directory.path,
      );
}

/// Version of the pack bundled in `assets/data/data.lpspack`.
Future<int> embeddedDictionaryVersion() async {
  final bytes = (await rootBundle.load('assets/data/data.lpspack')).buffer
      .asUint8List();
  return DictionaryPack.parse(bytes).version;
}

// Code point of cyrillic 'a' minus the byte it is stored as.
const _cyrillicOffset = 0x0430 - 127;

/// Builds a dictionary file in the format `DictionaryFactory` reads:
/// a header, one record per city and a closing record holding the count.
Uint8List buildDictionaryFile(int version, Map<String, int> countryCodes) {
  final bytes = BytesBuilder()
    ..add(
      (ByteData(12)
            ..setUint16(0, 0xFED0)
            ..setUint16(2, 0x01)
            ..setUint32(4, version)
            ..setUint32(8, countryCodes.length))
          .buffer
          .asUint8List(),
    );

  void addRecord(String name, int countryCode) {
    final encoded = [
      for (final char in name.codeUnits)
        char < 127 ? char : char - _cyrillicOffset,
    ];
    bytes
      ..add(
        (ByteData(4)..setUint32(0, encoded.length << 24 | countryCode)).buffer
            .asUint8List(),
      )
      ..add(encoded);
  }

  countryCodes.forEach(addRecord);
  addRecord('${countryCodes.length}cities', 0);

  return bytes.toBytes();
}
