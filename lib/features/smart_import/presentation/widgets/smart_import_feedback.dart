// 提供手动导入结果反馈，不把导入视为当前会话已选用。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/smart_import_preview.dart';

SnackBar smartImportFeedback({
  required SmartImportResult result,
  required VoidCallback onView,
  required VoidCallback onRetry,
}) {
  final missing = [
    if (result.worldbookLost) '世界书',
    if (result.regexLost) '正则',
    if (result.catalogResourcesLost) '附带资源',
  ];
  final String outcome;
  if (result.character case final saved?) {
    outcome = saved.added ? '角色卡已导入' : '角色卡已在角色库中';
  } else if (result.addedCount == 0) {
    outcome = '所选资源已存在';
  } else {
    outcome = '已导入 ${result.addedCount} 项'
        '${result.skippedCount == 0 ? '' : '，跳过 ${result.skippedCount} 项重复资源'}';
  }
  return SnackBar(
    persist: missing.isNotEmpty,
    showCloseIcon: missing.isNotEmpty,
    content: Text(
      missing.isEmpty ? outcome : '$outcome，${missing.join('、')}未能完整导入',
    ),
    action: SnackBarAction(
      label: missing.isEmpty ? '查看' : '重新导入',
      onPressed: missing.isEmpty ? onView : onRetry,
    ),
  );
}
