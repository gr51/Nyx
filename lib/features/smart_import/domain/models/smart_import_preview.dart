// 描述智能导入的只读预览、待保存草稿及确认后的资源定位结果。
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_pattern.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';

import 'smart_import_detection.dart';

final class SmartImportItem {
  const SmartImportItem({
    required this.name,
    required this.count,
    this.resourceKind,
    this.regexPatternProblem,
  });
  final String name;
  /// 预设提示词数、世界书条目数；正则和短语每项为一。
  final int count;
  final ResourceKind? resourceKind;
  final RegexPatternProblem? regexPatternProblem;
}

final class NativeUpgradeDraft {
  NativeUpgradeDraft({
    required this.rulePack,
    Iterable<NyxCardStatusHudItem> statusHud = const [],
    Iterable<String> detectedFeatures = const [],
    Iterable<String> warnings = const [],
  }) : statusHud = List.unmodifiable(statusHud),
       detectedFeatures = List.unmodifiable(detectedFeatures),
       warnings = List.unmodifiable(warnings);

  final RulePack rulePack;
  final List<NyxCardStatusHudItem> statusHud;
  final List<String> detectedFeatures;
  final List<String> warnings;
}

final class SmartImportPreview {
  SmartImportPreview({
    required this.kind,
    required this.fileName,
    List<SmartImportItem> items = const [],
    this.characterDraft,
    this.nativeUpgradeDraft,
    this.embeddedWorldbookEntries = 0,
    this.embeddedRegexCount = 0,
    List<CatalogResource> resources = const [],
    this.bundle,
    this.expectedRevision,
    this.requiresCompatibilityMode = false,
    this.noticeLabel,
    this.noticeMessage,
    this.importerIsCurrent,
  }) : items = List.unmodifiable(items),
       resources = List.unmodifiable(resources);

  final SmartImportKind kind;
  final String fileName;
  final List<SmartImportItem> items;
  final CharacterImportDraft? characterDraft;
  /// 可选的静态升级建议；不随角色卡保存或启用。
  final NativeUpgradeDraft? nativeUpgradeDraft;
  final int embeddedWorldbookEntries;
  final int embeddedRegexCount;
  final List<CatalogResource> resources;
  /// 仅在后台解析与目录预检之间携带原生备份；就绪预览已换成新身份草稿。
  final ResourceCatalogSnapshot? bundle;
  final int? expectedRevision;
  /// 静态建议；导入不会因此开启脚本执行或改变会话模式。
  final bool requiresCompatibilityMode;
  final String? noticeLabel;
  final String? noticeMessage;
  final bool Function()? importerIsCurrent;

  bool get canImport => SmartImportDetection(kind).canImport &&
      (characterDraft != null || resources.isNotEmpty || bundle != null);

  SmartImportPreview withCharacterDraft(CharacterImportDraft draft) =>
      SmartImportPreview(
        kind: kind,
        fileName: fileName,
        items: items,
        characterDraft: draft,
        nativeUpgradeDraft: nativeUpgradeDraft,
        embeddedWorldbookEntries: embeddedWorldbookEntries,
        embeddedRegexCount: embeddedRegexCount,
        resources: resources,
        bundle: bundle,
        expectedRevision: expectedRevision,
        requiresCompatibilityMode: requiresCompatibilityMode,
        noticeLabel: noticeLabel,
        noticeMessage: noticeMessage,
        importerIsCurrent: importerIsCurrent,
      );

  SmartImportPreview withResources(List<CatalogResource> drafts, int revision) =>
      SmartImportPreview(
        kind: kind,
        fileName: fileName,
        items: items,
        characterDraft: characterDraft,
        nativeUpgradeDraft: nativeUpgradeDraft,
        embeddedWorldbookEntries: embeddedWorldbookEntries,
        embeddedRegexCount: embeddedRegexCount,
        resources: drafts,
        expectedRevision: revision,
        requiresCompatibilityMode: requiresCompatibilityMode,
        noticeLabel: noticeLabel,
        noticeMessage: noticeMessage,
        importerIsCurrent: importerIsCurrent,
      );

  @override
  String toString() => 'SmartImportPreview(kind: $kind, content: <redacted>)';
}

typedef SmartImportedResource = ({String id, ResourceKind kind});

final class SmartImportResult {
  SmartImportResult({
    required this.kind,
    required this.addedCount,
    required this.skippedCount,
    this.character,
    this.worldbookLost = false,
    this.regexLost = false,
    this.catalogResourcesLost = false,
    List<SmartImportedResource> resources = const [],
  }) : resources = List.unmodifiable(resources);

  final SmartImportKind kind;
  final int addedCount;
  final int skippedCount;
  final SavedCharacter? character;
  final bool worldbookLost;
  final bool regexLost;
  final bool catalogResourcesLost;
  final List<SmartImportedResource> resources;

  @override
  String toString() => 'SmartImportResult(kind: $kind, content: <redacted>)';
}
