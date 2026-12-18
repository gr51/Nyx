// 解码 JSON 或 PNG 角色卡，校验字段并映射为统一的导入草稿。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:crypto/crypto.dart';
import 'package:nyx/features/chat_resources/domain/services/resource_compatibility_signals.dart';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_depth_prompt.dart';
import '../../domain/models/character_expression.dart';
import '../../domain/models/character_import_draft.dart';
import 'character_document_fields.dart';
import 'character_expression_assets.dart';
import 'nyxcard_document_codec.dart';
import 'png_character_metadata.dart';

CharacterImportDraft decodeCharacterFile(
  Uint8List bytes, {
  bool nativeOnly = false,
}) {
  if (isPng(bytes)) {
    final metadata = readCharacterPngDocument(bytes);
    if (metadata == null) {
      throw const CharacterImportException(
        CharacterImportIssue.missingCardMetadata,
      );
    }
    final document = metadata;
    final root = _jsonObject(document);
    if (nativeOnly && root['format'] != nyxCardDocumentFormat) {
      _unsupportedCard();
    }
    return CharacterImportDraft(
      card: decodeCharacterDocument(
        document,
        id: _idFor(bytes),
        nativeOnly: nativeOnly,
      ),
      sourceDocument: document,
      portraitBytes: bytes,
    );
  }
  if (!_looksLikeJson(bytes)) {
    throw const CharacterImportException(CharacterImportIssue.unsupported);
  }
  final root = _jsonObject(bytes);
  if (nativeOnly && root['format'] != nyxCardDocumentFormat) _unsupportedCard();
  final (format, fields) = _cardFields(root);
  return CharacterImportDraft(
    card: _mapCard(
      fields,
      format: format,
      id: _idFor(bytes),
      declaredRuntime: _declaredRuntime(root, format),
      expressionSprites: characterExpressionSpritesOf(root),
      hasNativeWorldbook: _hasNativeWorldbook(root, format),
    ),
    sourceDocument: bytes,
    portraitBytes: _embeddedPortrait(fields['avatar']),
  );
}

CharacterCard decodeCharacterDocument(
  Uint8List bytes, {
  required String id,
  bool nativeOnly = false,
}) {
  final root = _jsonObject(bytes);
  if (nativeOnly && root['format'] != nyxCardDocumentFormat) _unsupportedCard();
  final (format, fields) = _cardFields(root);
  return _mapCard(
    fields,
    format: format,
    id: id,
    declaredRuntime: _declaredRuntime(root, format),
    expressionSprites: characterExpressionSpritesOf(root),
    hasNativeWorldbook: _hasNativeWorldbook(root, format),
  );
}

String _idFor(Uint8List bytes) => 'import-${sha256.convert(bytes)}';

Never _unsupportedCard() =>
    throw const CharacterImportException(CharacterImportIssue.unsupported);

String? _declaredRuntime(Map<String, Object?> root, CharacterCardFormat format) {
  if (!root.containsKey('runtime')) return null;
  final runtime = root['runtime'];
  if (runtime is! Map || runtime['protocol'] is! String) _invalidCard();
  final protocol = runtime['protocol'] as String;
  if (!CharacterCard.isValidRuntimeProtocol(protocol)) _invalidCard();
  return protocol;
}

bool _looksLikeJson(Uint8List bytes) {
  final bom =
      bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf;
  for (var index = bom ? 3 : 0; index < bytes.length; index++) {
    switch (bytes[index]) {
      case 9 || 10 || 13 || 32:
        continue;
      default:
        return bytes[index] == 0x7b; // {
    }
  }
  return false;
}

/// 读取 PNG 卡片正文；格式分发只查看信封，不映射兼容字段。
Uint8List? readCharacterPngDocument(Uint8List bytes) {
  final metadata = inspectCharacterPng(bytes);
  return metadata == null ? null : _decodeMetadata(metadata);
}

Uint8List _decodeMetadata(Uint8List text) {
  if (_looksLikeJson(text)) return text;
  try {
    return base64Decode(utf8.decode(text).trim());
  } on FormatException {
    _invalidCard();
  }
}

Map<String, dynamic> _jsonObject(Uint8List bytes) {
  try {
    final text = utf8.decode(bytes);
    _checkRootCardDiscriminators(text);
    final root = decodeStrictJsonText(
      text,
      maxDepth: maxNyxCardDocumentDepth,
      onlyWhenRootField: (key: 'format', value: nyxCardDocumentFormat),
    );
    if (root is Map<String, dynamic>) return root;
  } on FormatException {
    _invalidCard();
  }
  _invalidCard();
}

// 格式判别键不可重复；作者扩展内部继续沿用酒馆卡既有的解析规则。
void _checkRootCardDiscriminators(String text) {
  final seen = <String>{};
  var depth = 0;
  final length = text.length;
  for (var i = 0; i < length; i++) {
    final code = text.codeUnitAt(i);
    if (code == 0x7b || code == 0x5b) {
      depth++;
    } else if (code == 0x7d || code == 0x5d) {
      depth--;
    } else if (code == 0x22) {
      final start = i;
      var closed = false;
      while (++i < length) {
        final inner = text.codeUnitAt(i);
        if (inner == 0x5c) {
          i++;
        } else if (inner == 0x22) {
          closed = true;
          break;
        }
      }
      if (!closed) throw const FormatException('Unclosed JSON string');
      if (depth != 1 || i - start > 256) continue;
      var next = i + 1;
      while (next < length) {
        final ws = text.codeUnitAt(next);
        if (ws != 0x20 && ws != 0x09 && ws != 0x0d && ws != 0x0a) break;
        next++;
      }
      if (next >= length || text.codeUnitAt(next) != 0x3a) continue;
      final key = jsonDecode(text.substring(start, i + 1));
      if ((key == 'format' || key == 'spec') && !seen.add(key as String)) {
        throw const FormatException('Duplicate card discriminator');
      }
    }
  }
}

/// 已知交换信封优先；额外作者 format 字段只随明确 V2/V3 spec 兼容。
CharacterCardFormat? characterCardFormatForEnvelope({
  required bool hasFormat,
  required Object? format,
  required bool hasSpec,
  required Object? spec,
}) {
  if (hasFormat) {
    switch (format) {
      case nyxCardDocumentFormat:
        return CharacterCardFormat.nyxCard;
      case 'nyx.quick-phrases' ||
          'nyx-resource-catalog' ||
          'nyx-model-configuration' ||
          'nyx-model-backup' ||
          'nyx-backup' ||
          'tables@1':
        return null;
      default:
        return switch (spec) {
          'chara_card_v3' => CharacterCardFormat.v3,
          'chara_card_v2' => CharacterCardFormat.v2,
          _ => null,
        };
    }
  }
  return switch (spec) {
    'chara_card_v3' => CharacterCardFormat.v3,
    'chara_card_v2' => CharacterCardFormat.v2,
    'chara_card_v1' when !hasFormat => CharacterCardFormat.v1,
    null when !hasFormat && !hasSpec => CharacterCardFormat.v1,
    _ => null,
  };
}

(CharacterCardFormat, Map<String, dynamic>) _cardFields(
  Map<String, dynamic> root,
) {
  final format = characterCardFormatForEnvelope(
    hasFormat: root.containsKey('format'),
    format: root['format'],
    hasSpec: root.containsKey('spec'),
    spec: root['spec'],
  );
  if (format == null) {
    throw const CharacterImportException(CharacterImportIssue.unsupported);
  }
  if (format == CharacterCardFormat.nyxCard) {
    final result = decodeNyxCardObject(root);
    if (result is! NyxCardDocumentSuccess) _invalidCard();
    final card = characterDocumentFields(result.document);
    return (format, card);
  }
  final fields = format == CharacterCardFormat.v1 ? root : root['data'];
  if (fields is! Map<String, dynamic>) _invalidCard();
  if (format == CharacterCardFormat.v1 &&
      (fields['description'] is! String || fields['first_mes'] is! String)) {
    _invalidCard();
  }
  return (format, fields);
}

CharacterCard _mapCard(
  Map<String, dynamic> fields, {
  required String id,
  required CharacterCardFormat format,
  String? declaredRuntime,
  CharacterExpressionSprites expressionSprites = const {},
  bool hasNativeWorldbook = false,
}) {
  final name = _text(fields, 'name').trim();
  if (name.isEmpty) _invalidCard();
  final description = _text(fields, 'description');
  final opening = _text(fields, 'first_mes');
  final personality = _text(fields, 'personality');
  final scenario = _text(fields, 'scenario');
  final systemPrompt = _optionalText(fields, 'system_prompt');
  final postHistory = _optionalText(fields, 'post_history_instructions');
  final example = _optionalText(fields, 'mes_example');
  // V1 files written by SillyTavern keep the notes under `creatorcomment`.
  final notes = _optionalText(fields, 'creator_notes');
  final creatorNotes = notes.isEmpty
      ? _optionalText(fields, 'creatorcomment')
      : notes;
  final native = format == CharacterCardFormat.nyxCard;
  final tags = fields['tags'];
  final book = fields['character_book'];
  final entries = book is Map<String, dynamic> ? book['entries'] : null;
  final greetings = _greetings(fields['alternate_greetings']);
  final extensions = native ? null : fields['extensions'];
  final requiresTavernCompatibility =
      declaredRuntime == CharacterCardRuntimeProtocol.tavernCompatibility.name ||
      (!native &&
          (_requiresTavernCompatibility(extensions) ||
              _hasEmbeddedScripts(
                extensions,
                opening: opening,
                greetings: greetings,
              )));
  return CharacterCard(
    id: id,
    name: name,
    description: description,
    openingMessage: opening,
    personality: personality,
    scenario: scenario,
    systemPrompt: systemPrompt,
    postHistoryInstructions: postHistory,
    messageExample: example,
    alternateGreetings: greetings,
    depthPrompt: _depthPrompt(native ? fields : extensions),
    hasEmbeddedScripts: native
        ? declaredRuntime != null &&
            declaredRuntime != CharacterCardRuntimeProtocol.nyxNative.name
        : _hasEmbeddedScripts(extensions, opening: opening, greetings: greetings),
    runtimeProtocol: requiresTavernCompatibility
        ? CharacterCardRuntimeProtocol.tavernCompatibility
        : CharacterCardRuntimeProtocol.nyxNative,
    declaredRuntimeProtocol: declaredRuntime,
    creatorNotes: creatorNotes,
    creator: _label(fields['creator']),
    characterVersion: _label(fields['character_version']),
    tags: tags is List
        ? List.unmodifiable(
            tags
                .whereType<String>()
                .map((tag) => tag.trim())
                .where((tag) => tag.isNotEmpty),
          )
        : const [],
    format: format,
    source: TestCharacterSource.imported,
    hasLorebook: hasNativeWorldbook || entries is List && entries.isNotEmpty,
    expressionSprites: expressionSprites,
  );
}

bool _hasNativeWorldbook(Map<String, dynamic> root, CharacterCardFormat format) {
  final resources = root['resources'];
  return format == CharacterCardFormat.nyxCard &&
      resources is Map && resources['worldbook'] != null;
}

bool _hasEmbeddedScripts(
  Object? value, {
  required String opening,
  required List<String> greetings,
}) =>
    hasFrontendMarkup(opening) ||
    greetings.any(hasFrontendMarkup) ||
    hasCompatibilityExtensions(value);

bool _requiresTavernCompatibility(Object? extensions) {
  if (extensions is! Map) return false;
  if (hasCompatibilityExtensions(extensions)) {
    return true;
  }
  final regexScripts = extensions['regex_scripts'];
  if (regexScripts is List &&
      regexScripts.any((script) =>
          script is Map &&
          script['replaceString'] is String &&
          _tavernApiCall.hasMatch(script['replaceString'] as String))) {
    return true;
  }
  return false;
}

final _tavernApiCall = RegExp(
  r'\b(?:TavernHelper|SillyTavern)\s*(?:\.|\[)|\b(?:getChatMessages|setChatMessages|createChatMessages|deleteChatMessages|rotateChatMessages|getVariables|getAllVariables|replaceVariables|insertOrAssignVariables|updateVariablesWith|injectPrompts|uninjectPrompts|generateRaw|generate|stopGenerationById|eventOn|eventOnce|eventEmit|eventMakeFirst|eventMakeLast|triggerSlash|getWorldbook|replaceWorldbook|updateWorldbookWith|getLorebookEntries|getWorldbookNames)\s*\(',
  caseSensitive: false,
);

String _text(Map<String, dynamic> fields, String key) {
  final value = fields[key];
  if (value == null) return '';
  if (value is! String) _invalidCard();
  return value;
}

/// Fields added after V1 are often null or mistyped in shared cards; a wrong
/// type there must not make the whole card unreadable.
String _optionalText(Map<String, dynamic> fields, String key) {
  final value = fields[key];
  return value is String ? value : '';
}

/// Short display metadata. Version numbers are frequently written as numbers.
String _label(Object? value) {
  final text = switch (value) {
    String() => value.trim(),
    num() => '$value',
    _ => '',
  };
  return text;
}

/// An array is expected; a lone string is accepted as a single greeting.
List<String> _greetings(Object? value) {
  final source = switch (value) {
    List() => value,
    String() => [value],
    _ => const <Object?>[],
  };
  final greetings = <String>[];
  for (final greeting in source) {
    if (greeting is! String ||
        (greeting.isNotEmpty && greeting.trim().isEmpty)) {
      continue;
    }
    greetings.add(greeting);
  }
  return List.unmodifiable(greetings);
}

CharacterDepthPrompt? _depthPrompt(Object? extensions) {
  final value = extensions is Map<String, dynamic>
      ? extensions['depth_prompt']
      : null;
  if (value is! Map<String, dynamic>) return null;
  final prompt = value['prompt'];
  if (prompt is! String || prompt.trim().isEmpty) return null;
  final rawDepth = value['depth'];
  final depth = switch (rawDepth) {
    num() when rawDepth.isFinite => rawDepth.toInt(),
    String() => int.tryParse(rawDepth.trim()),
    _ => null,
  };
  return CharacterDepthPrompt(
    prompt: prompt,
    depth: (depth ?? CharacterDepthPrompt.defaultDepth).clamp(
      0,
      CharacterDepthPrompt.maxDepth,
    ),
    role: switch (value['role']) {
      'user' => PromptRole.user,
      'assistant' => PromptRole.assistant,
      _ => PromptRole.system,
    },
  );
}

Uint8List? _embeddedPortrait(Object? avatar) {
  const prefix = 'data:image/png;base64,';
  if (avatar is! String || !avatar.startsWith(prefix)) return null;
  try {
    final bytes = base64Decode(avatar.substring(prefix.length));
    inspectCharacterPng(bytes, readMetadata: false);
    return bytes;
  } on FormatException {
    throw const CharacterImportException(CharacterImportIssue.invalidPortrait);
  }
}

Never _invalidCard() =>
    throw const CharacterImportException(CharacterImportIssue.invalidCard);
