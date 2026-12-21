// 合并实际改变的角色字段，保留导入文档中的原始元数据、扩展和世界书。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_depth_prompt.dart';
import '../../domain/repositories/character_repository.dart';

import 'character_document_fields.dart';
import 'nyxcard_document_codec.dart';

bool sameEditableCharacter(CharacterCard a, CharacterCard b) =>
    jsonEncode(_fields(a)) == jsonEncode(_fields(b)) &&
    a.depthPrompt == b.depthPrompt;

Uint8List editCharacterDocument(CharacterCard draft, {
  Uint8List? source,
  CharacterCard? baseline,
}) {
  if (draft.alternateGreetings.any((text) => text.isNotEmpty && text.trim().isEmpty) ||
      (draft.depthPrompt != null && (draft.depthPrompt!.depth < 0 ||
          draft.depthPrompt!.depth > CharacterDepthPrompt.maxDepth))) {
    throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
  }
  final raw = source == null
      ? draft.format == CharacterCardFormat.nyxCard
          ? <String, dynamic>{
              'format': nyxCardDocumentFormat,
              'version': nyxCardDocumentVersion,
              'card': <String, dynamic>{},
            }
          : <String, dynamic>{'spec': 'chara_card_v3', 'spec_version': '3.0', 'data': <String, dynamic>{}}
      : jsonDecode(utf8.decode(source)) as Map<String, dynamic>;
  final native = isNyxCardDocument(raw);
  final prompt = draft.depthPrompt;
  final data = characterDocumentFields(raw);
  final mirrorEnvelopeRoot = !native && !identical(raw, data);
  final previous = baseline == null ? null : _fields(baseline);
  final draftFields = _fields(draft);
  final editableFields = native ? nyxCardNarrativeFields(draftFields) : draftFields;
  for (final entry in editableFields.entries) {
    if (previous != null &&
        jsonEncode(previous[entry.key]) == jsonEncode(entry.value)) {
      continue;
    }
    data[entry.key] = entry.value;
    // 外层信封的旧格式根镜像只同步已经存在的字段。
    if (mirrorEnvelopeRoot && raw.containsKey(entry.key)) {
      raw[entry.key] = entry.value;
    }
    if (!native && entry.key == 'creator_notes') {
      if (data.containsKey('creatorcomment')) {
        data['creatorcomment'] = entry.value;
      }
      if (mirrorEnvelopeRoot && raw.containsKey('creatorcomment')) {
        raw['creatorcomment'] = entry.value;
      }
    }
  }
  if (prompt != baseline?.depthPrompt) {
    final Map<String, dynamic> depthContainer;
    if (native) {
      depthContainer = data;
    } else {
      final rawExtensions = data['extensions'];
      if (rawExtensions != null && rawExtensions is! Map<String, dynamic>) {
        throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
      }
      depthContainer =
          rawExtensions as Map<String, dynamic>? ?? <String, dynamic>{};
      data['extensions'] = depthContainer;
    }
    final oldDepth = depthContainer['depth_prompt'];
    final depth = oldDepth is Map<String, dynamic>
        ? Map.of(oldDepth)
        : <String, dynamic>{};
    depth['prompt'] = prompt?.prompt ?? '';
    if (prompt != null) {
      depth['depth'] = prompt.depth;
      depth['role'] = prompt.role.name;
    }
    depthContainer['depth_prompt'] = depth;
  }
  final bytes = Uint8List.fromList(utf8.encode(jsonEncode(raw)));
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
