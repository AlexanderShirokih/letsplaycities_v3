import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'dictionary_pack.dart';

/// Chooses the pack every consumer of dictionary data reads: the bundled one
/// or the one downloaded later, whichever is newer.
class DictionaryPackStore {
  static const embeddedPath = 'assets/data/data.lpspack';
  static const _downloadedName = 'data-last.lpspack';

  /// Files of the dictionary download that preceded packs
  static const _legacyNames = ['data-last.db2', 'data-last.db2.meta'];

  static Future<DictionaryPack>? _selected;

  /// Where the downloaded pack is installed
  static Future<File> get downloadedFile => getApplicationSupportDirectory()
      .then((dir) => File('${dir.path}/$_downloadedName'));

  /// The pack with the greater version, loaded once per process. A downloaded
  /// pack that is damaged or has a newer format than supported is ignored; the
  /// bundled pack wins a tie.
  static Future<DictionaryPack> selected() => _selected ??= _select();

  /// Forgets the selected pack, the next [selected] reads the files again
  static void invalidateCache() => _selected = null;

  static Future<DictionaryPack> _select() async {
    final embedded = DictionaryPack.parse(
      (await rootBundle.load(embeddedPath)).buffer.asUint8List(),
    );
    final downloaded = await _readDownloaded();

    return downloaded != null && downloaded.version > embedded.version
        ? downloaded
        : embedded;
  }

  static Future<DictionaryPack?> _readDownloaded() async {
    final File file;
    try {
      file = await downloadedFile;
      await _deleteLegacy(file.parent);
      if (!await file.exists()) return null;
    } on Exception {
      // No support directory or no access to it: the bundled pack is enough
      return null;
    }

    try {
      return DictionaryPack.parse(await file.readAsBytes())..validateSchemas();
    } on DictionaryPackException catch (e) {
      // A pack of a newer format may be fine for a newer app, leave it
      if (!e.unsupportedFormat) await _tryDelete(file);
      return null;
    } on FileSystemException {
      return null;
    }
  }

  static Future<void> _deleteLegacy(Directory dir) async {
    for (final name in _legacyNames) {
      await _tryDelete(File('${dir.path}/$name'));
    }
  }

  static Future<void> _tryDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Left for the next start
    }
  }

  /// Reads and checks the pack in [file] without installing it
  static Future<DictionaryPack> readFile(File file) async =>
      DictionaryPack.parse(await file.readAsBytes());
}
