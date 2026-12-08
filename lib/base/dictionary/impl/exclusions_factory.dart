import 'package:lets_play_cities/base/dictionary.dart';
import 'package:lets_play_cities/base/dictionary/exclusion_messages.dart';
import 'package:lets_play_cities/base/dictionary/impl/exclusions_impl.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack.dart';
import 'package:lets_play_cities/base/dictionary/pack/dictionary_pack_store.dart';

import '../country_list_loader.dart';

/// Builds [ExclusionsService] from `exclusions.json` of the chosen pack
class ExclusionsFactory {
  /// Sections of `exclusions.json` that map a name to a text, and the type
  /// each of them stands for. Unknown sections are skipped.
  static const _textSections = {
    'renamed': ExclusionType.cityWasRenamed,
    'alternative': ExclusionType.alternativeName,
    'incomplete': ExclusionType.incompleteName,
    'notACity': ExclusionType.notACity,
  };

  final CountryListLoaderService countryListLoaderService;
  final ExclusionMessages messages;

  ExclusionsFactory(this.countryListLoaderService, this.messages);

  /// Reads the exclusions of [pack], the chosen one when it is not given
  Future<ExclusionsService> createExclusions({DictionaryPack? pack}) async {
    pack ??= await DictionaryPackStore.selected();
    final json = pack.json(DictionaryPack.exclusionsFile);

    final countries = await countryListLoaderService.loadCountryList();

    return ExclusionsServiceImpl(
      exclusionsList: parseExclusions(json),
      messages: messages,
      countries: countries,
      states: parseStates(json),
    );
  }

  /// Names with their exclusion from the decoded `exclusions.json`
  static Map<String, Exclusion> parseExclusions(Object? json) {
    final result = <String, Exclusion>{};
    if (json is! Map) return result;

    _textSections.forEach((section, type) {
      final names = json[section];
      if (names is! Map) return;

      names.forEach((name, text) {
        if (name is String && text is String) {
          result[name] = Exclusion(type, text);
        }
      });
    });

    final regions = json['region'];
    if (regions is List) {
      for (final name in regions.whereType<String>()) {
        result[name] = Exclusion(ExclusionType.regionName, '');
      }
    }

    return result;
  }

  /// US state names from the decoded `exclusions.json`
  static List<String> parseStates(Object? json) {
    final states = json is Map ? json['states'] : null;

    return states is List ? states.whereType<String>().toList() : const [];
  }
}
