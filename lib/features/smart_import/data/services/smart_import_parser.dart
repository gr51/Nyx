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
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/rules/domain/services/rule_import_detector.dart';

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
      final nativeUpgradeDraft = _nativeUpgradeDraft(draft.card.name, root);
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
        nativeUpgradeDraft: nativeUpgradeDraft,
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

NativeUpgradeDraft? _nativeUpgradeDraft(String name, Map root) {
  final data = root['data'];
  final fields = data is Map ? data : root;
  if (fields is! Map) return null;
  final extensions = fields['extensions'];
  final features = <String>[];
  final warnings = <String>[];
  final hud = <NyxCardStatusHudItem>[];
  if (extensions is Map) {
    for (final key in ['status_bar', 'statusBar', 'statusbar']) {
      final raw = extensions[key];
      if (raw is! String || raw.trim().isEmpty) continue;
      features.add('tavern_status_bar');
      final staticHud = _parseStaticStatusHudSafely(raw) ??
          _statusHudFromStaticMvuMacros(raw);
      if (staticHud == null) {
        warnings.add('状态栏包含动态模板或复杂结构，已保留静态迁移提示。');
      } else {
        hud.addAll(staticHud);
      }
      break;
    }
    final regexScripts = extensions['regex_scripts'];
    if (regexScripts is List) {
      for (final script in regexScripts) {
        if (script is! Map || script['replaceString'] is! String) continue;
        final replacement = script['replaceString'] as String;
        if (!RegExp(r'get_message_variable::stat_data(?:\.|[.:：])',
                caseSensitive: false).hasMatch(replacement)) {
          continue;
        }
        features.add('tavern_status_bar');
        final staticHud = _parseStaticStatusHudSafely(replacement) ??
            _statusHudFromStaticMvuMacros(replacement);
        if (staticHud == null) {
          warnings.add('酒馆正则状态栏包含动态模板或复杂结构，已保留静态迁移提示。');
        } else {
          for (final item in staticHud) {
            if (hud.length >= NyxCardNativeBlueprint.maxStatusHudItems) break;
            if (hud.any((existing) => existing.key == item.key)) continue;
            hud.add(item);
          }
        }
      }
    }
  }
  final encoded = jsonEncode(root);
  final detected = const RuleImportDetector().detectFromText(
    encoded,
    packId: 'imported_${_safeId(name)}',
    packName: '$name 原生升级草案',
  );
  features.addAll(detected.detectedFeatures);
  warnings.addAll(detected.warnings);
  if (hud.isEmpty && detected.detectedFeatures.isEmpty && warnings.isEmpty) {
    return null;
  }
  return NativeUpgradeDraft(
    rulePack: detected.draftPack,
    statusHud: hud,
    detectedFeatures: features.toSet(),
    warnings: warnings.toSet(),
  );
}

String _safeId(String value) {
  final normalized = value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  if (normalized.isEmpty && value.isNotEmpty) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 'field_${hash.toRadixString(16)}';
  }
  return normalized.substring(0, normalized.length > 48 ? 48 : normalized.length);
}

List<NyxCardStatusHudItem>? _statusHudFromStaticMvuMacros(String source) {
  if (source.length > 8192) return null;
  final matches = RegExp(
    r'([^\r\n:：]{1,80})\s*[:：]\s*\{\{get_message_variable::stat_data(?:\.|[.:：])([^{}]+)\}\}',
    caseSensitive: false,
  ).allMatches(source);
  final items = <NyxCardStatusHudItem>[];
  final seen = <String>{};
  for (final match in matches) {
    final label = match[1]!.trim();
    final path = match[2]!.trim();
    final key = path.startsWith('stat_data.')
        ? path.substring('stat_data.'.length) : path;
    if (label.isEmpty || !NyxCardStatusHudItem.isValidKey(key) ||
        !seen.add(key)) continue;
    items.add(NyxCardStatusHudItem(key: key, label: label));
    if (items.length >= NyxCardNativeBlueprint.maxStatusHudItems) break;
  }
  return items.isEmpty ? null : items;
}

List<NyxCardStatusHudItem>? _parseStaticStatusHudSafely(String source) {
  try {
    return _parseStaticStatusHud(source);
  } on FormatException {
    return null;
  }
}

List<NyxCardStatusHudItem>? _parseStaticStatusHud(String source) {
  if (source.length > 8192 || source.contains('{{') || source.contains('<%') ||
      source.contains('javascript:') ||
      RegExp(r'<\s*(?:script|iframe|object|svg)\b', caseSensitive: false)
          .hasMatch(source)) {
    return null;
  }
  final lines = source
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</(?:p|div|li|tr|h[1-6])\s*>', caseSensitive: false), '\n')
      .split(RegExp(r'[\r\n]+'));
  final items = <NyxCardStatusHudItem>[];
  final seen = <String>{};
  for (final line in lines) {
    if (RegExp(r'<[^>]*>').hasMatch(line.replaceAll(RegExp(r'<[^>]*>'), ''))) {
      return null;
    }
    final text = line.replaceAll(RegExp(r'<[^>]*>'), ' ').trim();
    if (text.isEmpty) continue;
    final separator = text.indexOf(RegExp(r'[:：]'));
    if (separator <= 0 || separator == text.length - 1) return null;
    final label = text.substring(0, separator).trim();
    final value = text.substring(separator + 1).trim();
    final key = _safeId(label);
    if (!NyxCardStatusHudItem.isValidKey(key) || !seen.add(key) ||
        label.length > 80 || value.length > 128) {
      return null;
    }
    items.add(NyxCardStatusHudItem(key: key, label: label));
    if (items.length >= NyxCardNativeBlueprint.maxStatusHudItems) return items;
  }
  return items.isEmpty ? null : items;
}

SmartImportPreview _resources(SmartImportKind kind, String fileName,
    List<CatalogResource> resources, {bool requiresCompatibilityMode = false}) => SmartImportPreview(
      kind: kind, fileName: fileName, items: _items(resources), resources: resources,
      requiresCompatibilityMode: requiresCompatibilityMode || resources.whereType<RegexRule>()
          .any((rule) => hasFrontendMarkup(rule.replacement)));

/// 插件导入器的资源结果沿用内置资源预览，确认后走同一追加流程。
SmartImportPreview pluginImportPreview(
  String fileName,
  List<CatalogResource> resources,
) {
  final kinds = {for (final resource in resources) resource.kind};
  final kind = kinds.length != 1
      ? SmartImportKind.resourceBundle
      : switch (kinds.single) {
          ResourceKind.preset => SmartImportKind.preset,
          ResourceKind.worldbook => SmartImportKind.worldbook,
          ResourceKind.regex => SmartImportKind.regex,
          ResourceKind.quickPhrase => SmartImportKind.quickPhrase,
        };
  return _resources(kind, fileName, resources);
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
