// 定位角色文档的原始正文层，并为 NyxCard 提供声明式叙事字段投影。
import 'nyxcard_document_codec.dart';

const _nyxCardNarrativeKeys = {
  'name',
  'description',
  'personality',
  'scenario',
  'first_mes',
  'mes_example',
  'creator_notes',
  'creator',
  'character_version',
  'system_prompt',
  'post_history_instructions',
  'alternate_greetings',
  'tags',
  'depth_prompt',
};

Map<String, T> nyxCardNarrativeFields<T>(Map<String, T> fields) => {
  for (final entry in fields.entries)
    if (_nyxCardNarrativeKeys.contains(entry.key)) entry.key: entry.value,
};

bool isNyxCardDocument(Map<String, dynamic> document) =>
    document['format'] == nyxCardDocumentFormat;

Map<String, dynamic> characterDocumentFields(Map<String, dynamic> document) {
  if (isNyxCardDocument(document)) {
    return document['card'] as Map<String, dynamic>;
  }
  return switch (document['spec']) {
    'chara_card_v2' || 'chara_card_v3' =>
      document['data'] as Map<String, dynamic>,
    _ => document,
  };
}
