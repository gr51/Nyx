// 将角色卡导出失败映射为简短提示，不展示平台异常或私有路径。
import 'package:flutter/widgets.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/character_export.dart';

String characterExportFailureMessage(
  CharacterExportIssue issue, {
  BuildContext? context,
}) {
  final isEn = context != null && NyxStrings.of(context).isEnglish;
  return switch (issue) {
    CharacterExportIssue.unsupportedSource =>
      isEn ? 'Import this character card before exporting' : '请先导入这张角色卡再导出',
    CharacterExportIssue.unsupportedFormat =>
      isEn ? 'Cannot export in the selected format' : '无法导出为所选格式',
    CharacterExportIssue.missingSource =>
      isEn ? 'Original character card is missing. Please re-import' : '原始角色卡已丢失，请重新导入',
    CharacterExportIssue.unreadableSource =>
      isEn ? 'Could not read the original character card. Please retry' : '无法读取原始角色卡，请重试',
    CharacterExportIssue.invalidCard =>
      isEn ? 'Original character card is invalid. Please re-import' : '原始角色卡无效，请重新导入',
    CharacterExportIssue.missingPortrait =>
      isEn ? 'No local PNG portrait available to export' : '没有可导出的本地 PNG 头像',
    CharacterExportIssue.unreadablePortrait =>
      isEn ? 'Could not read the local PNG portrait' : '无法读取本地 PNG 头像',
    CharacterExportIssue.invalidPortrait =>
      isEn ? 'Local PNG portrait is invalid' : '本地 PNG 头像无效',
    CharacterExportIssue.unsupportedResources =>
      isEn ? 'Character card references assets that cannot be packaged' : '角色卡引用了无法打包的素材',
    CharacterExportIssue.tooLarge =>
      isEn ? 'Character card is too large to export' : '角色卡过大，无法导出',
    CharacterExportIssue.unavailable =>
      isEn ? 'File saving is unavailable. Please retry' : '文件保存不可用，请重试',
    CharacterExportIssue.busy =>
      isEn ? 'Please finish the current file save first' : '请先完成当前文件保存',
    CharacterExportIssue.saveFailed =>
      isEn ? 'Could not save character card. Please retry in another location' : '无法保存角色卡，请重试并选择其他位置',
  };
}

bool characterExportCanChangeFormat(CharacterExportIssue issue) =>
    switch (issue) {
      CharacterExportIssue.unsupportedFormat ||
      CharacterExportIssue.missingPortrait ||
      CharacterExportIssue.unreadablePortrait ||
      CharacterExportIssue.invalidPortrait ||
      CharacterExportIssue.unsupportedResources ||
      CharacterExportIssue.tooLarge => true,
      _ => false,
    };
