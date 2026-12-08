import 'package:flutter_test/flutter_test.dart';
import 'package:lets_play_cities/base/dictionary/impl/exclusions_factory.dart';
import 'package:lets_play_cities/base/dictionary/impl/exclusions_impl.dart';

void main() {
  const json = {
    'renamed': {'нур-султан': 'астана'},
    'incomplete': {'ростов': 'ростов-на-дону'},
    'notACity': {'куба': 'государство'},
    'region': ['урал'],
    'alternative': {'алматы': 'алма-ата'},
    'states': ['айдахо'],
    'future': {'x': 'y'},
  };

  test('maps sections to exclusion types', () {
    final list = ExclusionsFactory.parseExclusions(json);

    expect(list['нур-султан']!.type, ExclusionType.cityWasRenamed);
    expect(list['нур-султан']!.thing, 'астана');
    expect(list['ростов']!.type, ExclusionType.incompleteName);
    expect(list['куба']!.type, ExclusionType.notACity);
    expect(list['урал']!.type, ExclusionType.regionName);
    expect(list['алматы']!.type, ExclusionType.alternativeName);
    expect(list['алматы']!.thing, 'алма-ата');
  });

  test('skips unknown sections', () {
    expect(ExclusionsFactory.parseExclusions(json), hasLength(5));
    expect(ExclusionsFactory.parseExclusions(json).containsKey('x'), isFalse);
  });

  test('reads the states', () {
    expect(ExclusionsFactory.parseStates(json), ['айдахо']);
  });

  test('tolerates a missing section and malformed content', () {
    expect(
      ExclusionsFactory.parseExclusions(const {'region': 'урал'}),
      isEmpty,
    );
    expect(ExclusionsFactory.parseExclusions(null), isEmpty);
    expect(ExclusionsFactory.parseStates(const {}), isEmpty);
  });
}
