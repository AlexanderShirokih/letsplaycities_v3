import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lets_play_cities/base/dictionary/impl/country_list_loader_factory.dart';
import 'package:lets_play_cities/base/dictionary/impl/dictionary_factory.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack_store.dart';
import 'package:lets_play_cities/base/geo/route_data.dart';

import '../pack/pack_test_files.dart';
import 'dictionary_test_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  late int embeddedVersion;

  setUp(() async {
    supportDir = await Directory.systemTemp.createTemp('pack_pinning');
    fakeApplicationSupportDirectory(supportDir);
    embeddedVersion = await embeddedDictionaryVersion();
    DictionaryFactory.invalidateCache();
  });

  tearDown(() async {
    DictionaryFactory.invalidateCache();
    fakeApplicationSupportDirectory(null);
    await supportDir.delete(recursive: true);
  });

  test('loaders read the pack they are given, not the newest chosen', () async {
    final old = await DictionaryPackStore.selected();
    // An update installs while the game loads
    await File('${supportDir.path}/data-last.lpspack').writeAsBytes(
      buildPack(
        version: embeddedVersion + 1,
        cities: {'новоград': 91},
        countries: [
          {'id': 91, 'name': 'Новая'},
        ],
      ),
    );
    DictionaryFactory.invalidateCache();
    expect((await DictionaryPackStore.selected()).version, embeddedVersion + 1);

    final dictionary = await DictionaryFactory().createDictionary(pack: old);
    final countries = await CountryListLoaderServiceFactory()
        .createCountryList(pack: old)
        .loadCountryList();
    final route = await RouteData.load(pack: old);

    expect(dictionary.getAll(), contains('москва'));
    expect(countries.map((c) => c.name), isNot(contains('Новая')));
    expect(route.version, embeddedVersion);
  });
}
