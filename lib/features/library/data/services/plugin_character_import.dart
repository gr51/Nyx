// 校验格式插件返回的角色投影、来源身份、头像、托管素材及附带资源。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/import/json_format_probe.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/character_regex.dart';
import 'package:nyx/features/chat_resources/domain/services/character_worldbook.dart';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_depth_prompt.dart';
import '../../domain/models/character_expression.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import '../../domain/models/character_import_metadata.dart';
import 'character_card_decoder.dart';
import 'character_offline_assets.dart';
import 'png_character_metadata.dart';

CharacterImportDraft decodePluginCharacterImport(
  Map<String, Object?> result, {
  required Uint8List inputBytes,
}) {
  final format = switch (result['format']) {
    'v1' => CharacterCardFormat.v1,
    'v2' => CharacterCardFormat.v2,
    'v3' => CharacterCardFormat.v3,
    _ => _invalid(),
  };
  final source = _bytes(result['document']);
  if (source.isEmpty || source.length > maxCardDocumentBytes) _invalid();
  final markers = probeJsonFormat(source);
  if (characterCardFormatForEnvelope(
        hasFormat: markers.hasFormat,
        format: markers.format,
        hasSpec: markers.hasSpec,
        spec: markers.spec,
      ) != format) {
    _invalid();
  }
  final id = 'import-${sha256.convert(inputBytes)}';
  final cardDto = jsonDecode(utf8.decode(_bytes(result['card'])));
  if (cardDto is! Map<String, Object?>) _invalid();
  String text(String key, {bool required = false}) {
    final value = cardDto[key];
    if (value == null && !required) return '';
    if (value is! String) _invalid();
    return value;
  }

  final name = text('name', required: true).trim();
  if (name.isEmpty) _invalid();
  final rawGreetings = _strings(cardDto['alternateGreetings']);
  final rawTags = _strings(cardDto['tags']);
  final rawDepth = cardDto['depthPrompt'];
  final CharacterDepthPrompt? depthPrompt;
  if (rawDepth == null) {
    depthPrompt = null;
  } else if (rawDepth is Map<String, Object?> &&
      rawDepth['prompt'] is String &&
      rawDepth['depth'] is int) {
    depthPrompt = CharacterDepthPrompt(
      prompt: rawDepth['prompt'] as String,
      depth: (rawDepth['depth'] as int).clamp(0, CharacterDepthPrompt.maxDepth),
      role: switch (rawDepth['role']) {
        'user' => PromptRole.user,
        'assistant' => PromptRole.assistant,
        'system' => PromptRole.system,
        _ => _invalid(),
      },
    );
  } else {
    _invalid();
  }
  final rawSprites = cardDto['expressionSprites'];
  if (rawSprites is! Map<String, Object?>) _invalid();
  final sprites = <String, String>{};
  for (final entry in rawSprites.entries) {
    final value = entry.value;
    final label = normalizeCharacterExpression(entry.key);
    if (label == null || value is! String || !isCharacterOfflineAssetPath(value)) {
      _invalid();
    }
    sprites.putIfAbsent(label, () => value);
  }
  final protocol = cardDto['runtimeProtocol'];
  if (protocol is! String || !CharacterCard.isValidRuntimeProtocol(protocol)) {
    _invalid();
  }
  final declaredProtocol = cardDto['declaredRuntimeProtocol'];
  if (declaredProtocol != null &&
      (declaredProtocol is! String ||
          !CharacterCard.isValidRuntimeProtocol(declaredProtocol))) {
    _invalid();
  }
  for (final key in ['hasLorebook', 'hasEmbeddedScripts']) {
    if (cardDto[key] is! bool) _invalid();
  }
  final card = CharacterCard(
    id: id,
    name: name,
    description: text('description', required: true),
    openingMessage: text('openingMessage', required: true),
    personality: text('personality'),
    scenario: text('scenario'),
    systemPrompt: text('systemPrompt'),
    postHistoryInstructions: text('postHistoryInstructions'),
    messageExample: text('messageExample'),
    alternateGreetings: rawGreetings,
    depthPrompt: depthPrompt,
    creatorNotes: text('creatorNotes'),
    creator: text('creator'),
    characterVersion: text('characterVersion'),
    tags: rawTags,
    format: format,
    source: TestCharacterSource.imported,
    hasLorebook: cardDto['hasLorebook'] as bool,
    hasEmbeddedScripts: cardDto['hasEmbeddedScripts'] as bool,
    runtimeProtocol: protocol,
    declaredRuntimeProtocol: declaredProtocol as String?,
    expressionSprites: Map.unmodifiable(sprites),
  );

  final portrait = result['portrait'] == null ? null : _bytes(result['portrait']);
  final portraitFormat = result['portraitFormat'];
  final portraitValid = portrait == null ||
      (portraitFormat is String &&
          isUsableCharacterOfflineAsset('portrait.$portraitFormat', portrait));
  final rawAssets = result['offlineAssets'];
  if (rawAssets is! List) _invalid();
  final assets = <String, Uint8List>{};
  final foldedPaths = <String>{};
  for (final raw in rawAssets) {
    if (raw is! Map<String, Object?> || raw['path'] is! String) _invalid();
    final path = raw['path'] as String;
    final bytes = _bytes(raw['bytes']);
    if (!isCharacterOfflineAssetPath(path) ||
        !isUsableCharacterOfflineAsset(path, bytes) ||
        !foldedPaths.add(path.toLowerCase())) {
      _invalid();
    }
    assets[path] = bytes;
  }
  if (assets.isNotEmpty) CharacterOfflineAssetDocument.encode(assets, source);

  final rawIssues = result['resourceIssues'];
  if (rawIssues is! Map<String, Object?> ||
      rawIssues['worldbookLost'] is! bool || rawIssues['regexLost'] is! bool) {
    _invalid();
  }
  var worldbookLost = rawIssues['worldbookLost'] as bool;
  var regexLost = rawIssues['regexLost'] as bool;
  final rawResources = result['resources'];
  if (rawResources is! List) _invalid();
  final resources = <CatalogResource>[];
  final resourceIds = <String>{};
  for (final raw in rawResources) {
    if (raw is! Map<String, Object?>) _invalid();
    final kind = switch (raw['kind']) {
      'worldbook' => ResourceKind.worldbook,
      'regex' => ResourceKind.regex,
      _ => _invalid(),
    };
    try {
      final index = raw['index'];
      final resourceId = kind == ResourceKind.worldbook
          ? characterWorldbookId(id)
          : index is int && index >= 0 && index < maxCharacterRegexSourceEntries
          ? characterRegexRuleId(id, index)
          : null;
      final fields = ResourceCatalogMapper.decodeJson(_bytes(raw['resource']));
      if (resourceId == null || fields is! Map<String, Object?> ||
          !resourceIds.add(resourceId)) {
        throw const FormatException();
      }
      final resource = ResourceCatalogMapper.decodeResource(kind, {
        ...fields,
        'id': resourceId,
        'revision': 0,
      });
      ResourceCatalogMapper.validateResource(resource);
      resources.add(resource);
    } catch (_) {
      if (kind == ResourceKind.worldbook) {
        worldbookLost = true;
      } else {
        regexLost = true;
      }
    }
  }
  final rawSuggestions = result['suggestions'];
  if (rawSuggestions is! Map<String, Object?>) _invalid();
  List<String> sources(String key) {
    final raw = rawSuggestions[key];
    if (raw is! List) _invalid();
    return [for (final value in raw) utf8.decode(_bytes(value))];
  }
  int count(String key) {
    final value = rawSuggestions[key];
    if (value is! int || value < 0) _invalid();
    return value;
  }
  return CharacterImportDraft(
    card: card,
    sourceDocument: source,
    portraitBytes: portraitValid ? portrait : null,
    portraitError: portraitValid ? null : CharacterImportIssue.invalidPortrait,
    portraitNeedsNormalization: portrait != null && !isPng(portrait),
    portraitIsOptional: true,
    offlineAssets: assets,
    formatResources: (
      resources: resources,
      issues: (worldbookLost: worldbookLost, regexLost: regexLost),
    ),
    suggestions: CharacterImportSuggestions(
      statusHudSources: sources('statusHudSources'),
      ruleSources: sources('ruleSources'),
      worldbookEntryCount: count('worldbookEntryCount'),
      regexSourceCount: count('regexSourceCount'),
    ),
  );
}

Uint8List _bytes(Object? value) {
  if (value is Uint8List) return Uint8List.fromList(value);
  if (value is! List || value.any((v) => v is! int || v < 0 || v > 255)) {
    _invalid();
  }
  return Uint8List.fromList(value.cast<int>());
}

List<String> _strings(Object? value) {
  if (value is! List || value.any((v) => v is! String)) _invalid();
  return List.unmodifiable(value.cast<String>());
}

Never _invalid() =>
    throw const CharacterImportException(CharacterImportIssue.invalidCard);
