// 将角色卡导出失败映射为简短提示，不展示平台异常或私有路径。
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/character_export.dart';

String characterExportFailureMessage(
  CharacterExportIssue issue, [
  NyxStrings? s,
]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (issue) {
    CharacterExportIssue.unsupportedSource =>
      tr('请先导入这张角色卡再导出', 'Import this character card before exporting'),
    CharacterExportIssue.unsupportedFormat =>
      tr('无法导出为所选格式', 'Cannot export in the selected format'),
    CharacterExportIssue.missingSource =>
      tr('原始角色卡已丢失，请重新导入', 'Original character card is missing. Please re-import'),
    CharacterExportIssue.unreadableSource =>
      tr('无法读取原始角色卡，请重试', 'Could not read the original character card. Please retry'),
    CharacterExportIssue.invalidCard =>
      tr('原始角色卡无效，请重新导入', 'Original character card is invalid. Please re-import'),
    CharacterExportIssue.missingPortrait =>
      tr('没有可导出的本地 PNG 头像', 'No local PNG portrait available to export'),
    CharacterExportIssue.unreadablePortrait =>
      tr('无法读取本地 PNG 头像', 'Could not read the local PNG portrait'),
    CharacterExportIssue.invalidPortrait =>
      tr('本地 PNG 头像无效', 'Local PNG portrait is invalid'),
    CharacterExportIssue.unsupportedResources =>
      tr('角色卡引用了无法打包的素材', 'Character card references assets that cannot be packaged'),
    CharacterExportIssue.tooLarge =>
      tr('角色卡过大，无法导出', 'Character card is too large to export'),
    CharacterExportIssue.unavailable =>
      tr('文件保存不可用，请重试', 'File saving is unavailable. Please retry'),
    CharacterExportIssue.busy =>
      tr('请先完成当前文件保存', 'Please finish the current file save first'),
    CharacterExportIssue.saveFailed =>
      tr('无法保存角色卡，请重试并选择其他位置', 'Could not save character card. Please retry in another location'),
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
