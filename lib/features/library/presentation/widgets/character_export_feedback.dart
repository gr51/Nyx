// 将角色卡导出失败映射为简短提示，不展示平台异常或私有路径。
import '../../domain/models/character_export.dart';

String characterExportFailureMessage(CharacterExportIssue issue) =>
    switch (issue) {
      CharacterExportIssue.unsupportedSource => '请先导入这张角色卡再导出',
      CharacterExportIssue.missingSource => '原始角色卡已丢失，请重新导入',
      CharacterExportIssue.unreadableSource => '无法读取原始角色卡，请重试',
      CharacterExportIssue.invalidCard => '原始角色卡无效，请重新导入',
      CharacterExportIssue.tooLarge => '角色卡过大，无法导出',
      CharacterExportIssue.unavailable => '文件保存不可用，请重试',
      CharacterExportIssue.busy => '请先完成当前文件保存',
      CharacterExportIssue.saveFailed => '无法保存角色卡，请重试并选择其他位置',
    };
