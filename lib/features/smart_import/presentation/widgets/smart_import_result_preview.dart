// 展示内容识别后的角色或资源摘要，并为专用导入格式给出对应入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/preset_compatibility_notice.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/regex_labels.dart';

import '../../domain/models/smart_import_detection.dart';
import '../../domain/models/smart_import_preview.dart';
import 'character_import_preview.dart';
import 'smart_import_feedback.dart';

class SmartImportResultPreview extends StatelessWidget {
  const SmartImportResultPreview({
    super.key,
    required this.preview,
    required this.busy,
  });

  final SmartImportPreview preview;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final draft = preview.characterDraft;
    final presets = (preview.bundle?.presets ?? preview.resources.whereType<Preset>())
        .where((preset) => preset.stSource != null).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_kindLabel(preview.kind), style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        Text(
          preview.fileName,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        if (preview.canImport && preview.requiresCompatibilityMode) ...[
          Text('含前端或酒馆助手扩展，建议在聊天中使用兼容模式。',
              style: theme.textTheme.bodySmall),
          const SizedBox(height: 12),
        ],
        if (draft != null) ...[
          CharacterImportPreview(
            draft: draft,
            onChoosePortrait: null,
            showPortraitAction: false,
            allowViewingPortrait: !busy,
          ),
          if (preview.embeddedWorldbookEntries > 0 ||
              preview.embeddedRegexCount > 0) ...[
            const SizedBox(height: 12),
            Text([
              if (preview.embeddedWorldbookEntries > 0)
                '世界书 ${preview.embeddedWorldbookEntries} 条',
              if (preview.embeddedRegexCount > 0)
                '正则 ${preview.embeddedRegexCount} 条',
            ].join('、'), style: theme.textTheme.bodySmall),
          ],
        ],
        if (preview.nativeUpgradeDraft case final upgrade?) ...[
          const SizedBox(height: 12),
          Text('可生成原生升级草案', style: theme.textTheme.labelLarge),
          if (upgrade.statusHud.isNotEmpty)
            Text('状态栏 ${upgrade.statusHud.length} 项',
                style: theme.textTheme.bodySmall),
          if (upgrade.detectedFeatures.isNotEmpty)
            Text(upgrade.detectedFeatures.join('、'),
                style: theme.textTheme.bodySmall),
          for (final warning in upgrade.warnings)
            Text(warning, style: theme.textTheme.bodySmall),
        ],
        if (draft == null && preview.canImport)
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, item) in preview.items.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  ListTile(
                    title: Text(item.name),
                    subtitle: Text(switch (item.regexPatternProblem) {
                      final problem? => regexImportPatternNotice(problem),
                      null => '${item.count} 条',
                    }),
                  ),
                ],
              ],
            ),
          )
        else if (!preview.canImport)
          Text(switch (preview.kind) {
            SmartImportKind.chatHistory => '请在聊天页的导入聊天记录入口选择此文件。',
            SmartImportKind.plugin => '请在插件页安装；这里只识别，不执行插件。',
            SmartImportKind.tavernHelperScript => tavernHelperScriptImportGuidance,
            SmartImportKind.modelConfiguration => '请在模型配置页导入此文件。',
            _ => '请选择支持的导入文件。',
          }, style: theme.textTheme.bodyMedium),
        for (final preset in presets)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (presets.length > 1)
                  Text(preset.name, style: theme.textTheme.labelMedium),
                PresetCompatibilityNotice(
                  key: ValueKey(preset.id),
                  preset: preset,
                  showOrder: true,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

String _kindLabel(SmartImportKind kind) => switch (kind) {
  SmartImportKind.character => '角色卡',
  SmartImportKind.preset => '预设',
  SmartImportKind.worldbook => '世界书',
  SmartImportKind.regex => '正则',
  SmartImportKind.quickPhrase => '快捷短语',
  SmartImportKind.resourceBundle => '资源包',
  SmartImportKind.chatHistory => '聊天记录',
  SmartImportKind.plugin => '插件包',
  SmartImportKind.tavernHelperScript => '酒馆助手 (JSR) 脚本',
  SmartImportKind.modelConfiguration => '模型配置',
  SmartImportKind.unknown => '未知格式',
};
