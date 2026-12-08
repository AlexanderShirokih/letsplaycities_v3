import 'package:lets_play_cities/base/dictionary/country_entity.dart';
import 'package:lets_play_cities/base/dictionary/country_list_loader.dart';
import 'package:lets_play_cities/base/dictionary/impl/country_list_loader_factory.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack.dart';

/// Country list loader whose list comes from [load].
class FakeCountryLoaderFactory
    implements CountryListLoaderServiceFactory, CountryListLoaderService {
  final Future<List<CountryEntity>> Function() load;

  FakeCountryLoaderFactory(this.load);

  @override
  CountryListLoaderService createCountryList({DictionaryPack? pack}) => this;

  @override
  Future<List<CountryEntity>> loadCountryList() => load();
}
