// 展示静态检测出的导入草稿、不支持功能提示及规则和变量变更预览。
import 'package:material_ui/material_ui.dart';

import '../../domain/services/rule_import_detector.dart';

Future<bool> showRuleImportPreviewDialog(
  BuildContext context,
  RuleImportDetectionResult preview,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('检查导入草稿'),
        content: SizedBox(
          width: 560,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '检测到：${preview.detectedFeatures.isEmpty ? '未识别兼容特性' : preview.detectedFeatures.join('、')}',
              ),
              const SizedBox(height: 12),
              Text(
                '变量字段 · ${preview.draftPack.variableSchema.fields.length}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              for (final field in preview.draftPack.variableSchema.fields.take(
                16,
              ))
                Text(
                  '${field.key} · ${field.type.name} · ${field.defaultValue}',
                ),
              if (preview.draftPack.variableSchema.fields.length > 16)
                const Text('其余字段未显示'),
              const SizedBox(height: 12),
              Text(
                '规则草稿 · ${preview.draftPack.rules.length}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              for (final rule in preview.draftPack.rules.take(16))
                Text('${rule.name} · ${rule.trigger.name} · 停用'),
              if (preview.draftPack.rules.length > 16) const Text('其余规则未显示'),
              if (preview.warnings.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('需要处理的项目', style: Theme.of(context).textTheme.titleSmall),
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
            child: const Text('取消'),
          ),
          if (preview.draftPack.variableSchema.fields.isNotEmpty ||
              preview.draftPack.rules.isNotEmpty)
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('合并草稿'),
            ),
        ],
      ),
    ) ??
    false;
