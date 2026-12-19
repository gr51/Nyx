// 提供手动导入结果反馈，不把导入视为当前会话已选用。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/smart_import_preview.dart';

String smartImportErrorLabel(String error, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (error) {
    '文件或图片尺寸超出限制，请选择较小的文件。' =>
      tr(error, 'File or image exceeds the size limit. Please choose a smaller file.'),
    '无法读取文件，请重新选择。' =>
      tr(error, 'Could not read the file. Please choose another.'),
    '不支持 TPG 文件。' => tr(error, 'TPG files are not supported.'),
    '不是可识别的导入文件。' => tr(error, 'Unrecognized import file.'),
    '这张 PNG 不含角色资料，请选择导出的 PNG 角色卡。' =>
      tr(error, 'This PNG contains no character data. Choose an exported PNG character card.'),
    '这个 ZIP 不是角色卡包或插件包。' =>
      tr(error, 'This ZIP is not a character card or plugin package.'),
    '请选择 PNG、JSON 或 CHARX 角色卡。' =>
      tr(error, 'Choose a PNG, JSON, or CHARX character card.'),
    '角色资料不完整或无法读取，请重新导出角色卡。' =>
      tr(error, 'Character data is incomplete or unreadable. Export the character card again.'),
    '图片损坏或不是有效的 PNG，请换一张图片。' =>
      tr(error, 'Image is corrupted or is not a valid PNG. Please choose another.'),
    '图片损坏或格式不受支持，请换一张图片。' =>
      tr(error, 'Image is corrupted or unsupported. Please choose another.'),
    '无法读取图片，请重新选择。' =>
      tr(error, 'Could not read the image. Please choose another.'),
    '无法读取这个文件。' => tr(error, 'Could not read this file.'),
    '不是可识别的资源文件。' => tr(error, 'Unrecognized resource file.'),
    '资源内容超出限制。' => tr(error, 'Resource content exceeds the supported limit.'),
    '短语含命令、宏或自动执行设置。' =>
      tr(error, 'The phrase contains commands, macros, or auto-execution settings.'),
    '短语文件超出限制。' => tr(error, 'Phrase file exceeds the supported limit.'),
    '不是受支持的纯文本短语文件。' =>
      tr(error, 'Unsupported plain-text phrase file.'),
    '资源数量或内容超出限制，请减少选择。' =>
      tr(error, 'Resource count or size exceeds the limit. Reduce your selection.'),
    '目录已变化，请取消并重新导入。' =>
      tr(error, 'The catalog has changed. Cancel and import again.'),
    '无法读取资源目录，请重试。' =>
      tr(error, 'Could not read the resource catalog. Please retry.'),
    '不是可识别的资源包文件。' => tr(error, 'Unrecognized resource bundle.'),
    '无法导入，预览已保留，请重试。' =>
      tr(error, 'Could not import. The preview is preserved; please retry.'),
    '无法保存角色卡，请检查设备存储后重试。' =>
      tr(error, 'Could not save the character card. Check device storage and retry.'),
    '导入插件已停用或更新，请重新选择文件。' =>
      tr(error, 'The import plugin was disabled or updated. Choose the file again.'),
    _ => error,
  };
}

SnackBar smartImportFeedback({
  required SmartImportResult result,
  required VoidCallback onView,
  required VoidCallback onRetry,
  NyxStrings? s,
}) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  final missing = [
    if (result.worldbookLost) tr('世界书', 'Worldbook'),
    if (result.regexLost) tr('正则', 'Regex'),
    if (result.catalogResourcesLost) tr('附带资源', 'Related resources'),
  ];
  final String outcome;
  if (result.character case final saved?) {
    outcome = saved.added
        ? tr('角色卡已导入', 'Character card imported')
        : tr('角色卡已在角色库中', 'Character card is already in your library');
  } else if (result.addedCount == 0) {
    outcome = tr('所选资源已存在', 'The selected resources already exist');
  } else {
    final added = result.addedCount;
    final addedEnglish = added == 1 ? 'item' : 'items';
    final skipped = result.skippedCount;
    final skippedEnglish = skipped == 1 ? 'duplicate' : 'duplicates';
    final imported = tr('已导入 $added 项', 'Imported $added $addedEnglish');
    final skippedText = skipped == 0
        ? ''
        : tr('，跳过 $skipped 项重复资源', ', skipped $skipped $skippedEnglish');
    outcome = '$imported$skippedText';
  }
  final separator = s?.isEnglish == true ? ', ' : '、';
  return SnackBar(
    persist: missing.isNotEmpty,
    showCloseIcon: missing.isNotEmpty,
    content: Text(
      missing.isEmpty
          ? outcome
          : tr(
              '$outcome，${missing.join(separator)}未能完整导入',
              '$outcome. Could not fully import: ${missing.join(separator)}.',
            ),
    ),
    action: SnackBarAction(
      label: missing.isEmpty ? tr('查看', 'View') : tr('重新导入', 'Import Again'),
      onPressed: missing.isEmpty ? onView : onRetry,
    ),
  );
}
