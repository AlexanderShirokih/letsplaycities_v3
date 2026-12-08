import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import '../dictionary.dart';
import '../dictionary/impl/dictionary_factory.dart';
import '../dictionary/pack/dictionary_pack.dart';
import '../dictionary/pack/dictionary_pack_store.dart';
import 'geo_index.dart';
import 'world_outline.dart';

/// Dictionary and city coordinates of the chosen pack together with the world
/// outline
class RouteData {
  static const _worldPath = 'assets/data/world.bin';

  static RouteData? _cached;
  static WorldOutline? _world;

  /// Version of the pack [dictionary] and [geo] come from
  final int version;
  final DictionaryService dictionary;
  final GeoIndex geo;
  final WorldOutline world;

  @visibleForTesting
  const RouteData(this.dictionary, this.geo, this.world, {this.version = 0});

  /// Loads the data once per process and pack version, later calls only reset
  /// the dictionary
  static Future<RouteData> load({DictionaryPack? pack}) async {
    final cached = _cached;
    pack ??= await DictionaryPackStore.selected();

    if (cached != null && cached.version == pack.version) {
      cached.dictionary.reset();

      return cached;
    }

    final selected = await DictionaryFactory.loadSelected(pack: pack);
    final geo = GeoIndex.parse(selected.geo, selected.names, selected.version);
    final data = RouteData(
      selected.dictionary,
      geo,
      await loadWorld(),
      version: selected.version,
    );

    return _cached = data;
  }

  /// Loads only the world outline, without touching the dictionary
  static Future<WorldOutline> loadWorld() async {
    return _world ??= WorldOutline.parse(await rootBundle.load(_worldPath));
  }
}
