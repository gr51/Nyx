// 展示内容识别后的角色或资源摘要，并为专用导入格式给出对应入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/preset_compatibility_notice.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/regex_labels.dart';

import '../../domain/models/smart_import_detection.dart';
import '../../domain/models/smart_import_preview.dart';
import 'character_import_preview.dart';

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
    final s = NyxStrings.of(context);
    final draft = preview.characterDraft;
    final presets = (preview.bundle?.presets ?? preview.resources.whereType<Preset>())
        .where((preset) => preset.sourceArchive != null).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_kindLabel(preview, s), style: theme.textTheme.labelLarge),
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
          Text(s.text(
            '含前端或脚本扩展，建议启用对应兼容插件运行。',
            'Includes frontend or script extensions. Enable the relevant compatibility plugin to run them.',
          ), style: theme.textTheme.bodySmall),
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
                s.text(
                  '世界书 ${preview.embeddedWorldbookEntries} 条',
                  'Worldbook: ${preview.embeddedWorldbookEntries} ${preview.embeddedWorldbookEntries == 1 ? 'entry' : 'entries'}',
                ),
              if (preview.embeddedRegexCount > 0)
                s.text(
                  '正则 ${preview.embeddedRegexCount} 条',
                  'Regex: ${preview.embeddedRegexCount} ${preview.embeddedRegexCount == 1 ? 'rule' : 'rules'}',
                ),
            ].join(s.isEnglish ? ', ' : '、'), style: theme.textTheme.bodySmall),
          ],
        ],
        if (preview.nativeUpgradeDraft case final upgrade?) ...[
          const SizedBox(height: 12),
          Text(s.text('可生成原生升级草案', 'Native upgrade draft available'), style: theme.textTheme.labelLarge),
          if (upgrade.statusHud.isNotEmpty)
            Text(s.text(
              '状态栏 ${upgrade.statusHud.length} 项',
              'Status bar: ${upgrade.statusHud.length} ${upgrade.statusHud.length == 1 ? 'item' : 'items'}',
            ), style: theme.textTheme.bodySmall),
          if (upgrade.detectedFeatures.isNotEmpty)
            Text(upgrade.detectedFeatures.join(s.isEnglish ? ', ' : '、'),
                style: theme.textTheme.bodySmall),
          for (final warning in upgrade.warnings)
            Text(_localizeUpgradeWarning(s, warning), style: theme.textTheme.bodySmall),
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
                      final problem? => regexImportPatternNotice(problem, s),
                      null => s.text(
                        '${item.count} 条',
                        '${item.count} ${item.count == 1 ? 'item' : 'items'}',
                      ),
                    }),
                  ),
                ],
              ],
            ),
          )
        else if (!preview.canImport)
          Text(switch (preview.kind) {
            SmartImportKind.chatHistory => s.text(
              '请在聊天页的导入聊天记录入口选择此文件。',
              'Choose this file from the chat history import option on the Chats page.',
            ),
            SmartImportKind.plugin => s.text(
              '请在插件页安装；这里只识别，不执行插件。',
              'Install this on the Plugins page. This preview only identifies plugins; it does not run them.',
            ),
            SmartImportKind.notice => preview.noticeMessage ?? s.text(
              '请选择支持的导入文件。',
              'Choose a supported import file.',
            ),
            SmartImportKind.modelConfiguration => s.text(
              '请在模型配置页导入此文件。',
              'Import this file from the Model Configuration page.',
            ),
            _ => s.text('请选择支持的导入文件。', 'Choose a supported import file.'),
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

String _localizeUpgradeWarning(NyxStrings s, String warning) => switch (warning) {
  '不支持此状态 HUD 节点类型' => s.text(
    warning,
    'This status HUD node type is not supported.',
  ),
  _ => warning,
};

String _kindLabel(SmartImportPreview preview, NyxStrings s) => switch (preview.kind) {
  SmartImportKind.character => s.text('角色卡', 'Character Card'),
  SmartImportKind.preset => s.text('预设', 'Preset'),
  SmartImportKind.worldbook => s.text('世界书', 'Worldbook'),
  SmartImportKind.regex => s.text('正则', 'Regex'),
  SmartImportKind.quickPhrase => s.text('快捷短语', 'Quick Phrases'),
  SmartImportKind.resourceBundle => s.text('资源包', 'Resource Bundle'),
  SmartImportKind.chatHistory => s.text('聊天记录', 'Chat History'),
  SmartImportKind.plugin => s.text('插件包', 'Plugin Package'),
  SmartImportKind.notice => preview.noticeLabel ?? s.text('导入提示', 'Import Notice'),
  SmartImportKind.modelConfiguration => s.text('模型配置', 'Model Configuration'),
  SmartImportKind.unknown => s.text('未知格式', 'Unknown Format'),
};
