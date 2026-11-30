// 合并实际改变的角色字段，保留导入文档中的原始元数据、扩展和世界书。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_depth_prompt.dart';
import '../../domain/models/character_import_limits.dart';
import '../../domain/repositories/character_repository.dart';

bool sameEditableCharacter(CharacterCard a, CharacterCard b) =>
    jsonEncode(_fields(a)) == jsonEncode(_fields(b)) &&
    a.depthPrompt == b.depthPrompt;

Uint8List editCharacterDocument(CharacterCard draft, {
  Uint8List? source,
  CharacterCard? baseline,
}) {
  if (draft.creator.length > 160 || draft.characterVersion.length > 160 ||
      draft.alternateGreetings.any((text) => text.isNotEmpty && text.trim().isEmpty) ||
      (draft.depthPrompt != null && (draft.depthPrompt!.depth < 0 ||
          draft.depthPrompt!.depth > CharacterDepthPrompt.maxDepth))) {
    throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
  }
  final raw = source == null
      ? <String, dynamic>{'spec': 'chara_card_v3', 'spec_version': '3.0', 'data': <String, dynamic>{}}
      : jsonDecode(utf8.decode(source)) as Map<String, dynamic>;
  final data = baseline?.format == CharacterCardFormat.v1
      ? raw
      : raw['data'] as Map<String, dynamic>;
  final previous = baseline == null ? null : _fields(baseline);
  for (final entry in _fields(draft).entries) {
    if (previous != null && jsonEncode(previous[entry.key]) == jsonEncode(entry.value)) continue;
    data[entry.key] = entry.value;
    // 酒馆导出的 V2/V3 卡可能在根层保留 V1 镜像；只同步已经存在的
    // 已知字段，避免导出时 data 是新值而旧格式读者仍读到编辑前的内容。
    if (!identical(raw, data) && raw.containsKey(entry.key)) {
      raw[entry.key] = entry.value;
    }
    if (entry.key == 'creator_notes') {
      if (data.containsKey('creatorcomment')) {
        data['creatorcomment'] = entry.value;
      }
      if (!identical(raw, data) && raw.containsKey('creatorcomment')) {
        raw['creatorcomment'] = entry.value;
      }
    }
  }
  final prompt = draft.depthPrompt;
  if (prompt != baseline?.depthPrompt) {
    final rawExtensions = data['extensions'];
    if (rawExtensions != null && rawExtensions is! Map<String, dynamic>) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    final extensions = rawExtensions as Map<String, dynamic>? ?? <String, dynamic>{};
    final oldDepth = extensions['depth_prompt'];
    final depth = oldDepth is Map<String, dynamic> ? Map.of(oldDepth) : <String, dynamic>{};
    depth['prompt'] = prompt?.prompt ?? '';
    if (prompt != null) {
      depth['depth'] = prompt.depth;
      depth['role'] = prompt.role.name;
    }
    extensions['depth_prompt'] = depth;
    data['extensions'] = extensions;
  }
  final bytes = Uint8List.fromList(utf8.encode(jsonEncode(raw)));
  if (bytes.length > maxCardDocumentBytes) {
    throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
  }
  return bytes;
}

Map<String, Object?> _fields(CharacterCard card) => {
  'name': card.name.trim(),
  'description': card.description,
  'personality': card.personality,
  'scenario': card.scenario,
  'first_mes': card.openingMessage,
  'mes_example': card.messageExample,
  'creator_notes': card.creatorNotes,
  'creator': card.creator,
  'character_version': card.characterVersion,
  'system_prompt': card.systemPrompt,
  'post_history_instructions': card.postHistoryInstructions,
  'alternate_greetings': card.alternateGreetings,
  'tags': card.tags,
};
