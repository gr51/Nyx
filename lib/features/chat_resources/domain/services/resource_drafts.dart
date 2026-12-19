// 为共享资源生成独立副本草稿，重建资源与嵌套身份并保留规则语义，不写入目录或会话。
import 'package:nyx/domain/services/opaque_id.dart';

import '../models/resource_catalog_limits.dart';
import '../models/resource_catalog_snapshot.dart';

CatalogResource duplicateResourceDraft(CatalogResource source) {
  final id = newOpaqueId();
  final name = _copyName(source.name);
  return switch (source) {
    Preset() => _duplicatePreset(source, id, name),
    Worldbook() => Worldbook(
      id: id,
      name: name,
      source: source.source,
      entries: [
        for (final entry in source.entries) entry.copyWith(id: newOpaqueId()),
      ],
    ),
    RegexRule() => RegexRule(
      id: id,
      name: name,
      pattern: source.pattern,
      replacement: source.replacement,
      trimStrings: source.trimStrings,
      scriptPlacements: source.scriptPlacements,
      scriptType: source.scriptType,
      scriptSource: source.scriptSource,
      scope: source.scope,
      enabled: false,
      runOnEdit: source.runOnEdit,
      literalReplacement: source.literalReplacement,
      macroMode: source.macroMode,
      minDepth: source.minDepth,
      maxDepth: source.maxDepth,
    ),
    QuickPhrase() => QuickPhrase(
      id: id,
      name: name,
      actionName: source.actionName,
      text: source.text,
    ),
  };
}

Preset _duplicatePreset(Preset source, String id, String name) {
  final ids = <String, String>{};
  for (final prompt in source.prompts) {
    ids[prompt.id] = newOpaqueId();
  }
  for (final oldId in source.sourceArchive?.promptIds ?? const <String>[]) {
    ids.putIfAbsent(oldId, newOpaqueId);
  }
  for (final oldId
      in source.sourceArchive?.promptIdentifiers?.keys ?? const <String>[]) {
    ids.putIfAbsent(oldId, newOpaqueId);
  }
  for (final group in source.promptOrders) {
    ids[group.id] = newOpaqueId();
  }
  return Preset(
    id: id,
    name: name,
    prompts: [
      for (final prompt in source.prompts) prompt.copyWith(id: ids[prompt.id]),
    ],
    promptOrders: [
      for (final order in source.promptOrders) order.remapIds(ids),
    ],
    defaultPromptOrderId: ids[source.defaultPromptOrderId],
    selectedPromptOrderId: ids[source.selectedPromptOrderId],
    sampling: source.sampling,
    contextTokens: source.contextTokens,
    newChatPrompt: source.newChatPrompt,
    newExampleChatPrompt: source.newExampleChatPrompt,
    squashSystemMessages: source.squashSystemMessages,
    sourceArchive: source.sourceArchive?.remapIds(ids),
  );
}

String _copyName(String name) {
  const suffix = ' 副本';
  final prefix = StringBuffer();
  for (final rune in name.trim().runes) {
    final character = String.fromCharCode(rune);
    if (prefix.length + character.length >
        ResourceCatalogLimits.name - suffix.length) {
      break;
    }
    prefix.write(character);
  }
  return '${prefix.toString().trimRight()}$suffix';
}
