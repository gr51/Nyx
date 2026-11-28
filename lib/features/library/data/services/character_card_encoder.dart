// 优先导出原始角色卡元数据，保留未知扩展并剔除私有状态和本地路径。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_export.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import 'character_card_decoder.dart';
import 'character_card_export_resources.dart';

typedef CharacterExportDocument = ({String suggestedName, Uint8List bytes});

CharacterExportDocument encodeCharacterCardExport(
  CharacterCard card, {
  Uint8List? sourceDocument,
}) {
  final metadata = encodeCharacterExportMetadata(
    card,
    sourceDocument: sourceDocument,
    format: CharacterExportFormat.json,
  );
  return (suggestedName: metadata.suggestedName, bytes: metadata.bytes);
}

typedef CharacterExportMetadata = ({
  String suggestedName,
  Uint8List bytes,
  CharacterCardFormat cardFormat,
  String? charxPortraitPath,
  Set<String> charxAssetPaths,
});

CharacterExportMetadata encodeCharacterExportMetadata(
  CharacterCard card, {
  Uint8List? sourceDocument,
  required CharacterExportFormat format,
  bool hasPortrait = true,
  Set<String> hostedPaths = const {},
}) {
  try {
    final Map<String, dynamic> document;
    if (sourceDocument != null) {
      decodeCharacterDocument(sourceDocument, id: card.id);
      document =
          jsonDecode(utf8.decode(sourceDocument)) as Map<String, dynamic>;
    } else {
      if (card.source != TestCharacterSource.builtIn) {
        throw const CharacterExportException(
          CharacterExportIssue.missingSource,
        );
      }
      document = _builtInDocument(card);
    }
    _removePrivateFields(document);
    if (document['data'] case final Map<String, dynamic> data) {
      _removePrivateFields(data);
    }
    final safe = _publicValue(document, 0) as Map<String, Object?>;
    final isJson = format == CharacterExportFormat.json;
    final projection = isJson
        ? null
        : projectCharacterExportResources(
            safe,
            format,
            hasPortrait: hasPortrait,
            hostedPaths: hostedPaths,
          );
    final output = _BoundedExportBytes();
    final encoder = JsonUtf8Encoder(isJson ? '  ' : null)
        .startChunkedConversion(output);
    encoder.add(projection?.document ?? safe);
    encoder.close();
    output.add(const [10]);
    final bytes = output.bytes.takeBytes();
    final exported = decodeCharacterDocument(bytes, id: card.id);
    return (
      suggestedName: _fileName(exported.name, format),
      bytes: bytes,
      cardFormat: exported.format,
      charxPortraitPath: projection?.portraitPath,
      charxAssetPaths: projection?.assetPaths ?? const <String>{},
    );
  } on CharacterImportException catch (error) {
    throw CharacterExportException(
      error.issue == CharacterImportIssue.fileTooLarge
          ? CharacterExportIssue.tooLarge
          : CharacterExportIssue.invalidCard,
    );
  } on FormatException {
    throw const CharacterExportException(CharacterExportIssue.invalidCard);
  }
}

Map<String, dynamic> _builtInDocument(CharacterCard card) => {
  'spec': 'chara_card_v2',
  'spec_version': '2.0',
  'data': {
    'name': card.name,
    'description': card.description,
    'personality': card.personality,
    'scenario': card.scenario,
    'first_mes': card.openingMessage,
    'mes_example': card.messageExample,
    'creator_notes': card.creatorNotes,
    'system_prompt': card.systemPrompt,
    'post_history_instructions': card.postHistoryInstructions,
    'alternate_greetings': card.alternateGreetings,
    'tags': card.tags,
    'creator': card.creator,
    'character_version': card.characterVersion,
    'extensions': {
      if (card.depthPrompt case final depth?)
        'depth_prompt': {
          'prompt': depth.prompt,
          'depth': depth.depth,
          'role': depth.role.name,
        },
    },
  },
};

void _removePrivateFields(Map<String, dynamic> fields) {
  for (final key in const [
    'id',
    'source',
    'avatar',
    'chat',
    'chats',
    'chat_metadata',
    'json_data',
    'fav',
    'favorite',
    'create_date',
    'last_mes',
    'chat_size',
    'date_last_chat',
    'session',
    'sessions',
    'model',
    'models',
    'modelTarget',
    'modelConnection',
    'model_connection',
    'model_target',
    'session_id',
    'sessionId',
    'provider',
    'providers',
    'routingCursors',
    'sourceDocument',
    'portraitBytes',
  ]) {
    fields.remove(key);
  }
  final extensions = fields['extensions'];
  if (extensions is! Map<String, dynamic>) return;
  extensions.remove('fav');
  // Local CAS identities/activation fences are not portable character data.
  // Keep tavern_helper.variables (and unknown extensions) on the public path.
  extensions.remove('nyx_character_variables');
  final dsh = extensions['dsh_tavern'];
  final stage = dsh is Map<String, dynamic> ? dsh['stage'] : null;
  if (stage is Map<String, dynamic>) {
    stage.remove('skinChoice');
    stage.remove('switches');
  }
}

Object? _publicValue(Object? value, int depth, {String? field}) {
  if (depth > 128) {
    throw const CharacterExportException(CharacterExportIssue.invalidCard);
  }
  if (value is Map<String, dynamic>) {
    return <String, Object?>{
      for (final entry in value.entries)
        if (!_privateKey(entry.key))
          entry.key: _publicValue(entry.value, depth + 1, field: entry.key),
    };
  }
  if (value is List) {
    return [
      for (final item in value) _publicValue(item, depth + 1, field: field),
    ];
  }
  // Author text and regex syntax are not file metadata. Only strip paths from
  // explicit resource-location fields; never erase a whole authored paragraph.
  if (value is String &&
      characterResourceLocationFields.contains(field?.toLowerCase()) &&
      _localPath(value)) {
    return '';
  }
  return value;
}

final class _BoundedExportBytes extends ByteConversionSinkBase {
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (chunk.length > maxCardDocumentBytes - bytes.length) {
      throw const CharacterExportException(CharacterExportIssue.tooLarge);
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}

bool _privateKey(String key) {
  final normalized = key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  return const {
        'portraitpath',
        'localpath',
        'filepath',
        'diskpath',
        'documentpath',
        'sourcepath',
        'apikey',
        'apikeys',
        'xapikey',
        'authorization',
        'proxyauthorization',
        'accesstoken',
        'refreshtoken',
      }.contains(normalized) ||
      normalized.contains('apikey') ||
      normalized.contains('secret') ||
      normalized == 'token' ||
      normalized.endsWith('token') ||
      normalized.contains('password') ||
      normalized.contains('credential') ||
      normalized == 'cookie' ||
      normalized == 'apiserver' ||
      normalized == 'proxyurl' ||
      normalized.contains('baseurl');
}

bool _localPath(String value) {
  final text = value.trim();
  return text.startsWith(r'\') ||
      RegExp(r'\b[a-zA-Z]:[\\/]').hasMatch(text) ||
      RegExp(r'\b(file|content)://', caseSensitive: false).hasMatch(text) ||
      RegExp(
        r'(^|[\s"\x27(=])/(data|storage|sdcard|Users|home|private|var|tmp|mnt|Volumes|etc)/',
      ).hasMatch(text);
}

String _fileName(String name, CharacterExportFormat format) {
  var stem = name
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f]'), '_')
      .replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
  stem = String.fromCharCodes(stem.runes.take(80));
  if (stem.isEmpty ||
      RegExp(
        r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
        caseSensitive: false,
      ).hasMatch(stem)) {
    stem = 'character';
  }
  return '$stem.${format.name}';
}
