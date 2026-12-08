import 'package:lets_play_cities/base/dictionary/country_entity.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack_store.dart';

import '../country_list_loader.dart';

/// Implementation of [CountryListLoaderService] that loads the country list
/// from `countries.json` of the chosen dictionary pack.
class CountryListLoaderServiceFactory {
  CountryListLoaderService createCountryList() =>
      _CountryListLoaderServiceImpl();
}

class _CountryListLoaderServiceImpl extends CountryListLoaderService {
  @override
  Future<List<CountryEntity>> loadCountryList() async {
    final pack = await DictionaryPackStore.selected();
    final list = pack.json(DictionaryPack.countriesFile) as List<dynamic>;

    return [
      for (final entry in list.cast<Map<String, dynamic>>())
        CountryEntity(
          entry['name'] as String,
          entry['id'] as int,
          entry['hasSiblingCity'] == true,
        ),
    ];
  }
}
