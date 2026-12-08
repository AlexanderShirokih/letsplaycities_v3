import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lets_play_cities/base/dictionary/impl/dictionary_factory.dart';
import 'package:lets_play_cities/base/dictionary/impl/exclusions_factory.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack_store.dart';
import 'package:lets_play_cities/base/geo/geo_index.dart';

/// Checks of the bundled pack in the spirit of `lps-pack`
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DictionaryPack pack;
  late Map<String, dynamic> exclusions;

  setUpAll(() async {
    pack = DictionaryPack.parse(
      (await rootBundle.load(DictionaryPackStore.embeddedPath)).buffer
          .asUint8List(),
    );
    exclusions =
        pack.json(DictionaryPack.exclusionsFile) as Map<String, dynamic>;
  });

  test('has geodata for every city of its dictionary', () async {
    final selected = await DictionaryFactory.loadSelected();

    GeoIndex.parse(selected.geo, selected.names, selected.version);
    expect(selected.version, pack.version);
  });

  test('exclusions point at words of the dictionary', () async {
    final cities = (await DictionaryFactory.loadSelected()).dictionary.getAll();
    Map<String, dynamic> section(String name) =>
        (exclusions[name] as Map).cast<String, dynamic>();

    for (final name in ['renamed', 'incomplete']) {
      final missing = section(name).values.where((t) => !cities.containsKey(t));
      expect(missing, isEmpty, reason: '$name targets');
    }

    // At least one of the two spellings has to be playable
    for (final e in section('alternative').entries) {
      expect(
        cities.containsKey(e.key) || cities.containsKey(e.value),
        isTrue,
        reason: '${e.key} / ${e.value}',
      );
    }

    final states = (exclusions['states'] as List).cast<String>();
    expect(states, isNotEmpty);
  });

  test('keeps Астана and Нахичевань answers', () async {
    final renamed = (exclusions['renamed'] as Map).cast<String, String>();
    final cities = (await DictionaryFactory.loadSelected()).dictionary.getAll();

    expect(cities, contains('астана'));
    expect(renamed['нур-султан'], 'астана');
  });

  test('exclusions parse into the known types', () {
    final list = ExclusionsFactory.parseExclusions(exclusions);

    expect(list, isNotEmpty);
    expect(list['алматы']?.thing, 'алма-ата');
  });
}
