// 构造世界书未知策略、空值与非对象槽位的纯合成样本，供 v10 混合迁移测试共用。
import 'dart:convert';

import 'package:nyx/features/chat_resources/data/services/st_worldbook_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

Map<String, dynamic> syntheticMigrationWorldbookDocument({bool array = false}) {
  final entries = <String, Object?>{
    '0': {
      'uid': 71, 'key': ['塔'], 'content': '合成可执行', 'constant': true,
      'position': 0, 'probability': 0, 'useProbability': false,
      'sticky': 2, 'cooldown': 3, 'unknown': null,
    },
    '1': null,
    '2': {
      'uid': 72, 'key': [], 'content': '仅归档作者注释前',
      'constant': true, 'position': 2, 'order': 900, 'sticky': 9,
    },
    '3': '未知条目槽位',
    '4': {
      'uid': 73, 'key': [], 'content': '仅归档作者注释后',
      'constant': true, 'position': 3, 'order': 900, 'cooldown': 9,
      'outletName': null,
    },
    '5': {
      'uid': 74, 'key': [], 'content': '仅归档出口', 'constant': true,
      'position': 7, 'outletName': 'synthetic-outlet', 'order': 900,
      'delayUntilRecursion': 2.5, 'automationId': 'synthetic-automation',
      'vectorized': true, 'matchCharacterDescription': true,
      'matchCharacterPersonality': true, 'matchCharacterDepthPrompt': true,
      'matchPersonaDescription': true, 'matchScenario': true,
      'matchCreatorNotes': true, 'triggers': ['continue', null, 19],
      'future': {'values': [null, true, {'untouched': '合成'}]},
    },
    '6': [17, null, '非对象'],
    '7': {
      'uid': 75, 'key': [], 'content': '未知位置', 'constant': true,
      'position': 91, 'probability': null, 'sticky': 9,
    },
    '8': {
      'uid': 76, 'key': [], 'content': '仅归档匹配策略', 'constant': true,
      'position': 0, 'useGroupScoring': true, 'matchScenario': true,
      'characterFilter': {'names': ['synthetic'], 'tags': []},
    },
  };
  return {
    'spec': 'lorebook_v3',
    'future_wrapper': {'absentIsNotNull': null},
    'data': {
      'name': '合成归档世界书',
      'future_book': [false, {'key': '值'}],
      'entries': array ? entries.values.toList() : entries,
    },
  };
}

Worldbook syntheticMigrationWorldbook({bool array = false}) {
  var next = 0;
  return importStWorldbook(
    utf8.encode(jsonEncode(syntheticMigrationWorldbookDocument(array: array))),
    name: '合成来源',
    id: 'worldbook-archive',
    newId: () => 'archive-entry-${++next}',
  );
}
