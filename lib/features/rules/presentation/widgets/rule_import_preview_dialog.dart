// 展示静态检测出的导入草稿、不支持功能提示及规则和变量变更预览。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/services/rule_import_detector.dart';

Future<bool> showRuleImportPreviewDialog(
  BuildContext context,
  RuleImportDetectionResult preview,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) {
        final s = NyxStrings.of(context);
        return AlertDialog(
          scrollable: true,
          title: Text(s.text('检查导入草稿', 'Review Import Draft')),
          content: SizedBox(
            width: 560,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  s.text(
                    '检测到：${preview.detectedFeatures.isEmpty ? '未识别兼容特性' : preview.detectedFeatures.join('、')}',
                    'Detected: ${preview.detectedFeatures.isEmpty ? 'No compatible features detected' : preview.detectedFeatures.join(', ')}',
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  s.text(
                    '变量字段 · ${preview.draftPack.variableSchema.fields.length}',
                    'Variable Fields · ${preview.draftPack.variableSchema.fields.length}',
                  ),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                for (final field in preview.draftPack.variableSchema.fields.take(
                  16,
                ))
                  Text(
                    '${field.key} · ${field.type.name} · ${field.defaultValue}',
                  ),
                if (preview.draftPack.variableSchema.fields.length > 16)
                  Text(s.text('其余字段未显示', 'Remaining fields not shown')),
                const SizedBox(height: 12),
                Text(
                  s.text(
                    '规则草稿 · ${preview.draftPack.rules.length}',
                    'Rule Drafts · ${preview.draftPack.rules.length}',
                  ),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                for (final rule in preview.draftPack.rules.take(16))
                  Text(
                    '${rule.name} · ${rule.trigger.name} · ${s.text('停用', 'Disabled')}',
                  ),
                if (preview.draftPack.rules.length > 16)
                  Text(s.text('其余规则未显示', 'Remaining rules not shown')),
                if (preview.warnings.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    s.text('需要处理的项目', 'Items Requiring Attention'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  for (final warning in preview.warnings.take(20))
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        warning,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            if (preview.draftPack.variableSchema.fields.isNotEmpty ||
                preview.draftPack.rules.isNotEmpty)
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(s.text('合并草稿', 'Merge Draft')),
              ),
          ],
        );
      },
    ) ??
    false;
