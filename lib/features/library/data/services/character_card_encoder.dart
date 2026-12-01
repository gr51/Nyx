// 分别编码 Nyx 原生信封和酒馆角色卡，保留作者字段并移除对应格式的本地状态。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_export.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import 'character_document_fields.dart';
import 'character_card_decoder.dart';
import 'character_card_export_resources.dart';
import 'character_export_privacy_codec.dart';

typedef CharacterExportDocument = ({String suggestedName, Uint8List bytes});

CharacterExportDocument encodeCharacterCardExport(
  CharacterCard card, {
  Uint8List? sourceDocument,
}) {
  if (card.format == CharacterCardFormat.nyxCard) {
    return encodeNyxCharacterCardExport(card, sourceDocument: sourceDocument);
  }
  final metadata = encodeCharacterExportMetadata(
    card,
    sourceDocument: sourceDocument,
    format: CharacterExportFormat.json,
  );
  return (suggestedName: metadata.suggestedName, bytes: metadata.bytes);
}

/// 原生导出保留完整信封与卡体，移除明确本地状态槽位和宿主定位字段。
CharacterExportDocument encodeNyxCharacterCardExport(
  CharacterCard card, {
  Uint8List? sourceDocument,
}) {
  if (card.format != CharacterCardFormat.nyxCard) {
    throw const CharacterExportException(CharacterExportIssue.invalidCard);
  }
  if (sourceDocument == null) {
    throw const CharacterExportException(CharacterExportIssue.missingSource);
  }
  if (sourceDocument.length > maxCardDocumentBytes) {
    throw const CharacterExportException(CharacterExportIssue.tooLarge);
  }
  try {
    final decoded = decodeCharacterDocument(sourceDocument, id: card.id);
    if (decoded.format != CharacterCardFormat.nyxCard) {
      throw const CharacterExportException(CharacterExportIssue.invalidCard);
    }
    final document =
        jsonDecode(utf8.decode(sourceDocument)) as Map<String, dynamic>;
    _requireExportDepth(document, 0);
    final fields = document['card'] as Map<String, dynamic>;
    // 保留原生信封和扩展，仅移除明确的本地状态槽位与宿主定位字段。
    _removeLocalCardFields(fields);
    removeCharacterExportLocalLocators(document);
    return (
      suggestedName: _fileName(decoded.name, CharacterExportFormat.json)
          .replaceFirst(RegExp(r'\.json$'), '.nyxcard'),
      bytes: _encodeExportJson(document, pretty: true),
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
  if (card.format == CharacterCardFormat.nyxCard &&
      format == CharacterExportFormat.json) {
    final document = encodeNyxCharacterCardExport(
      card,
      sourceDocument: sourceDocument,
    );
    return (
      suggestedName: document.suggestedName,
      bytes: document.bytes,
      cardFormat: CharacterCardFormat.nyxCard,
      charxPortraitPath: null,
      charxAssetPaths: const <String>{},
    );
  }
  try {
    final Map<String, dynamic> document;
    if (sourceDocument != null) {
      final decoded = decodeCharacterDocument(sourceDocument, id: card.id);
      final native = decoded.format == CharacterCardFormat.nyxCard;
      if (native != (card.format == CharacterCardFormat.nyxCard)) {
        throw const CharacterExportException(CharacterExportIssue.invalidCard);
      }
      // 酒馆信封承载叙事投影；原生声明仅作为扩展数据保留，不赋予酒馆执行语义。
      document = native
          ? _builtInDocument(
              decoded,
              nativeDeclarations: _nativeDeclarations(sourceDocument),
            )
          : jsonDecode(utf8.decode(sourceDocument)) as Map<String, dynamic>;
    } else {
      if (card.source != TestCharacterSource.builtIn ||
          card.format == CharacterCardFormat.nyxCard) {
        throw const CharacterExportException(
          CharacterExportIssue.missingSource,
        );
      }
      document = _builtInDocument(card);
    }
    final isJson = format == CharacterExportFormat.json;
    _removePrivateDocumentFields(document);
    removeCharacterExportLocalLocators(document);
    _requireExportDepth(document, 0);
    final projection = isJson
        ? null
        : projectCharacterExportResources(
            document,
            format,
            hasPortrait: hasPortrait,
            hostedPaths: hostedPaths,
          );
    final bytes = _encodeExportJson(
      projection?.document ?? document,
      pretty: isJson,
    );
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
  } on CharacterExportException {
    rethrow;
  } on FormatException {
    throw const CharacterExportException(CharacterExportIssue.invalidCard);
  }
}

Map<String, dynamic> _builtInDocument(
  CharacterCard card, {
  Map<String, dynamic>? nativeDeclarations,
}) => {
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
      if (nativeDeclarations?.containsKey('native') ?? false)
        'nyxcard_native': nativeDeclarations!['native'],
    },
    if (nativeDeclarations?.containsKey('assets') ?? false)
      'assets': nativeDeclarations!['assets'],
  },
};

Map<String, dynamic> _nativeDeclarations(Uint8List sourceDocument) {
  final root = jsonDecode(utf8.decode(sourceDocument)) as Map<String, dynamic>;
  final card = root['card'];
  if (card is! Map<String, dynamic>) {
    throw const CharacterExportException(CharacterExportIssue.invalidCard);
  }
  return {
    if (card.containsKey('native')) 'native': card['native'],
    if (root.containsKey('assets')) 'assets': root['assets'],
  };
}

void _removePrivateDocumentFields(Map<String, dynamic> document) {
  _removeLocalCardFields(document);
  final fields = characterDocumentFields(document);
  if (!identical(fields, document)) _removeLocalCardFields(fields);
}

void _removeLocalCardFields(Map<String, dynamic> fields) {
  // source 属于作者原文，不能按字符串值猜测为本地来源标记。
  // 这些键只在卡片根和标准 data 层保留为本地元数据槽位。
  for (final key in const [
    'id',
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
    'portraitPath',
    'portrait_path',
    'localPath',
    'local_path',
    'filePath',
    'file_path',
    'diskPath',
    'disk_path',
    'documentPath',
    'document_path',
    'sourcePath',
    'source_path',
    'apiKey',
    'api_key',
    'apiKeys',
    'api_keys',
    'x-api-key',
    'authorization',
    'proxy-authorization',
    'accessToken',
    'access_token',
    'refreshToken',
    'refresh_token',
  ]) {
    fields.remove(key);
  }
  // 角色变量的修订和回执是本地状态；tavern_helper.variables 是卡片数据。
  if (fields['extensions'] case final Map<String, dynamic> extensions) {
    extensions.remove('fav');
    extensions.remove('nyx_character_variables');
    final dsh = extensions['dsh_tavern'];
    final stage = dsh is Map<String, dynamic> ? dsh['stage'] : null;
    if (stage is Map<String, dynamic>) {
      stage.remove('skinChoice');
      stage.remove('switches');
    }
  }
}

void _requireExportDepth(Object? value, int depth) {
  if (depth > 128) {
    throw const CharacterExportException(CharacterExportIssue.invalidCard);
  }
  final children = switch (value) {
    Map<String, dynamic> map => map.values,
    List<dynamic> list => list,
    _ => const [],
  };
  for (final child in children) {
    _requireExportDepth(child, depth + 1);
  }
}

Uint8List _encodeExportJson(Object? document, {required bool pretty}) {
  final output = _BoundedExportBytes();
  final encoder = JsonUtf8Encoder(pretty ? '  ' : null)
      .startChunkedConversion(output);
  encoder.add(document);
  encoder.close();
  output.add(const [10]);
  return output.bytes.takeBytes();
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

String _fileName(String name, CharacterExportFormat format) {
  var stem = name
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f-\x9f]'), '_')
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
