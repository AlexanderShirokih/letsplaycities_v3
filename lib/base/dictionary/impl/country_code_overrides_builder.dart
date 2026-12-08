import 'package:lets_play_cities/base/dictionary/countrycode_overrides.dart';
import 'package:lets_play_cities/base/dictionary/impl/countrycode_overrides_impl.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack_store.dart';

/// Helper class used to create [CountryCodeOverrides] service
class CountryCodeOverridesBuilder {
  final String _currentLocale;

  /// Creates new builder instance with [_currentLocale]
  const CountryCodeOverridesBuilder(this._currentLocale);

  /// Reads `overrides.json` of the chosen dictionary pack
  Future<CountryCodeOverrides> build() async {
    final pack = await DictionaryPackStore.selected();

    return CountryCodeOverridesImpl.fromString(
      pack.text(DictionaryPack.overridesFile),
      _currentLocale,
    );
  }
}
