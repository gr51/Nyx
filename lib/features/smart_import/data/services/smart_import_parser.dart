// 在内容识别后分发既有解析器，生成预览及附带资源规模，不写入仓库。
import 'dart:typed_data';

import 'package:nyx/features/chat_resources/data/services/import_json.dart';
import 'package:nyx/features/chat_resources/data/services/quick_phrase_codec.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rules.dart';
import 'package:nyx/features/chat_resources/domain/services/resource_compatibility_signals.dart';
import 'package:nyx/features/library/data/services/nyx_character_import.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';

import '../../domain/models/smart_import_detection.dart';
import '../../domain/models/smart_import_preview.dart';
import 'smart_import_detector.dart';

SmartImportPreview parseSmartImport(
  Uint8List bytes, {
  required String fileName,
  bool nativeOnly = false,
}) {
  final detection = detectSmartImport(bytes, nativeOnly: nativeOnly);
  final kind = detection.kind;
  final displayName = importLabel(
      fileName.length > 512 ? fileName.substring(0, 512) : fileName, '导入文件');
  final clean = withoutSmartImportBom(bytes);
  switch (kind) {
    case SmartImportKind.unknown:
      throw SmartImportException(switch (detection.unknownReason) {
        SmartImportUnknownReason.pngWithoutCard => SmartImportIssue.pngWithoutCard,
        SmartImportUnknownReason.unrelatedZip => SmartImportIssue.unrelatedZip,
        SmartImportUnknownReason.unrecognized || null => SmartImportIssue.unsupported,
      });
    case SmartImportKind.chatHistory:
    case SmartImportKind.plugin:
    case SmartImportKind.modelConfiguration:
      return SmartImportPreview(kind: kind, fileName: displayName);
    case SmartImportKind.tavernHelperScript:
      return SmartImportPreview(kind: kind, fileName: displayName,
          requiresCompatibilityMode: true);
    case SmartImportKind.character:
      final CharacterImportDraft draft;
      try {
        draft = decodeNyxCharacterImport(bytes);
      } on CharacterImportException catch (error) {
        if (error.issue != CharacterImportIssue.unsupported) rethrow;
        throw const SmartImportException(SmartImportIssue.unsupported);
      }
      return SmartImportPreview(
        kind: kind,
        fileName: displayName,
        items: [SmartImportItem(name: draft.card.name, count: 1)],
        characterDraft: draft,
      );
    case SmartImportKind.preset:
    case SmartImportKind.worldbook:
    case SmartImportKind.regex:
      throw const SmartImportException(SmartImportIssue.unsupported);
    case SmartImportKind.quickPhrase:
      return _resources(kind, displayName, QuickPhraseCodec.decode(clean).phrases);
    case SmartImportKind.resourceBundle:
      final bundle = ResourceBundleMapper.decode(clean);
      final resources = [
        for (final resourceKind in ResourceKind.values) ...bundle.resources(resourceKind),
      ];
      if (resources.isEmpty) {
        throw const ResourceImportException(ResourceImportIssue.unrecognized);
      }
      return SmartImportPreview(kind: kind, fileName: displayName,
          items: _items(resources), bundle: bundle);
  }
}

SmartImportPreview _resources(SmartImportKind kind, String fileName,
    List<CatalogResource> resources, {
      bool requiresCompatibilityMode = false,
      bool Function()? importerIsCurrent,
    }) => SmartImportPreview(
      kind: kind, fileName: fileName, items: _items(resources), resources: resources,
      importerIsCurrent: importerIsCurrent,
      requiresCompatibilityMode: requiresCompatibilityMode || resources.whereType<RegexRule>()
          .any((rule) => hasFrontendMarkup(rule.replacement)));

/// 插件导入器的资源结果沿用内置资源预览，确认后走同一追加流程。
SmartImportPreview pluginImportPreview(
  String fileName,
  List<CatalogResource> resources, {
  CharacterImportDraft? character,
  bool Function()? importerIsCurrent,
}) {
  if (character != null) {
    return SmartImportPreview(
      kind: SmartImportKind.character,
      fileName: fileName,
      items: [SmartImportItem(name: character.card.name, count: 1), ..._items(resources)],
      characterDraft: character,
      resources: resources,
      importerIsCurrent: importerIsCurrent,
      requiresCompatibilityMode: character.card.hasEmbeddedScripts,
    );
  }
  final kinds = {for (final resource in resources) resource.kind};
  final kind = kinds.length != 1
      ? SmartImportKind.resourceBundle
      : switch (kinds.single) {
          ResourceKind.preset => SmartImportKind.preset,
          ResourceKind.worldbook => SmartImportKind.worldbook,
          ResourceKind.regex => SmartImportKind.regex,
          ResourceKind.quickPhrase => SmartImportKind.quickPhrase,
        };
  return _resources(
    kind,
    fileName,
    resources,
    importerIsCurrent: importerIsCurrent,
  );
}

List<SmartImportItem> _items(List<CatalogResource> resources) => [
  for (final resource in resources)
    SmartImportItem(
      name: resource.name,
      resourceKind: resource.kind,
      count: switch (resource) {
        Preset() => resource.prompts.length,
        Worldbook() => resource.entries.length,
        RegexRule() || QuickPhrase() => 1,
      },
      regexPatternProblem: resource is RegexRule
          ? diagnoseRegexRulePattern(resource.pattern, resource.macroMode)
          : null,
    ),
];
