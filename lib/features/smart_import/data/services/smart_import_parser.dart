// 在内容识别后分发既有解析器，生成预览及附带资源规模，不写入仓库。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/features/chat_resources/data/services/import_json.dart';
import 'package:nyx/features/chat_resources/data/services/quick_phrase_codec.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_importer.dart';
import 'package:nyx/features/chat_resources/data/services/st_regex_importer.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rules.dart';
import 'package:nyx/features/chat_resources/domain/services/resource_compatibility_signals.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/charx_character_decoder.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';

import '../../domain/models/smart_import_detection.dart';
import '../../domain/models/smart_import_preview.dart';
import 'smart_import_detector.dart';

SmartImportPreview parseSmartImport(Uint8List bytes, {required String fileName}) {
  final detection = detectSmartImport(bytes);
  final kind = detection.kind;
  final displayName = importLabel(
      fileName.length > 512 ? fileName.substring(0, 512) : fileName, '导入文件');
  final name = importLabel(displayName.replaceFirst(RegExp(r'\.[^.]+$'), ''), '导入资源');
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
      // 原生信封由角色解码器通过共享 codec 校验，解析失败直接结束导入。
      final draft = isCharacterArchive(bytes)
          ? decodeCharacterArchive(bytes) : decodeCharacterFile(bytes);
      final items = [SmartImportItem(name: draft.card.name, count: 1)];
      if (draft.card.format == CharacterCardFormat.nyxCard) {
        return SmartImportPreview(
          kind: kind,
          fileName: displayName,
          items: items,
          characterDraft: draft,
        );
      }
      final root = jsonDecode(utf8.decode(draft.sourceDocument)) as Map;
      final data = root['data'];
      final fields = data is Map ? data : root;
      final book = fields['character_book'];
      final entries = book is Map ? book['entries'] : null;
      final extensions = fields['extensions'];
      final scripts = extensions is Map ? extensions['regex_scripts'] : null;
      return SmartImportPreview(
        kind: kind,
        fileName: displayName,
        items: items,
        characterDraft: draft,
        embeddedWorldbookEntries: entries is List ? entries.length : 0,
        embeddedRegexCount: scripts is List ? scripts.length : 0,
        requiresCompatibilityMode: draft.card.hasEmbeddedScripts,
      );
    case SmartImportKind.preset:
      // 预设归档保留原始字节标记；仅解析兼容信号时解码 JSON。
      final preset = importStPreset(bytes, name: name);
      final source = importJsonObject(bytes);
      return _resources(kind, displayName, [preset],
          requiresCompatibilityMode: hasCompatibilityExtensions(source['extensions']));
    case SmartImportKind.worldbook:
      return _resources(kind, displayName, [importStWorldbook(clean, name: name)]);
    case SmartImportKind.regex:
      final raw = jsonDecode(utf8.decode(clean));
      if (raw is List && raw.length > ResourceCatalogLimits.resourcesPerKind) {
        throw const ResourceImportException(ResourceImportIssue.tooLarge);
      }
      return _resources(kind, displayName, [
        for (final rule in importStRegexScripts(clean, name: name))
          rule.copyWith(enabled: false),
      ]);
    case SmartImportKind.quickPhrase:
      return _resources(kind, displayName, QuickPhraseCodec.decode(clean).phrases);
    case SmartImportKind.resourceBundle:
      if (bytes.length > ResourceBundleMapper.maxBytes) {
        throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
      }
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
    List<CatalogResource> resources, {bool requiresCompatibilityMode = false}) => SmartImportPreview(
      kind: kind, fileName: fileName, items: _items(resources), resources: resources,
      requiresCompatibilityMode: requiresCompatibilityMode || resources.whereType<RegexRule>()
          .any((rule) => hasFrontendMarkup(rule.replacement)));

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
