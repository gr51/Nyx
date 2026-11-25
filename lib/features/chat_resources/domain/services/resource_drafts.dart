// 为共享资源生成独立副本草稿，重建资源与嵌套身份并保留全部规则语义，不写入目录。
import 'package:nyx/domain/services/opaque_id.dart';

import '../models/preset_prompt.dart';
import '../models/resource_catalog_limits.dart';
import '../models/resource_catalog_snapshot.dart';

CatalogResource duplicateResourceDraft(CatalogResource source) {
  final id = newOpaqueId();
  final name = _copyName(source.name);
  return switch (source) {
    Preset() => Preset(
      id: id,
      name: name,
      prompts: [
        for (final prompt in source.prompts)
          PresetPrompt(
            id: newOpaqueId(),
            name: prompt.name,
            slot: prompt.slot,
            role: prompt.role,
            content: prompt.content,
            enabled: prompt.enabled,
            depth: prompt.depth,
            order: prompt.order,
            cardOverride: prompt.cardOverride,
          ),
      ],
      sampling: source.sampling,
      newChatPrompt: source.newChatPrompt,
      newExampleChatPrompt: source.newExampleChatPrompt,
      squashSystemMessages: source.squashSystemMessages,
    ),
    Worldbook() => Worldbook(
      id: id,
      name: name,
      entries: [
        for (final entry in source.entries)
          entry.copyWith(id: newOpaqueId()),
      ],
    ),
    RegexRule() => RegexRule(
      id: id,
      name: name,
      pattern: source.pattern,
      replacement: source.replacement,
      trimStrings: source.trimStrings,
      placements: source.placements,
      scope: source.scope,
      enabled: source.enabled,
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
