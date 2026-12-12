// 提供应用中英文双语本地化支持（简体中文 / English），不依赖代码生成。
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// 应用支持的语言偏好：跟随系统、简体中文、English。
enum AppLanguage { system, zh, en }

const defaultAppLanguage = AppLanguage.system;

extension AppLanguageLocale on AppLanguage {
  Locale? toLocale() => switch (this) {
    AppLanguage.system => null,
    AppLanguage.zh => const Locale('zh', 'CN'),
    AppLanguage.en => const Locale('en'),
  };
}

/// 应用文案契约；默认提供简体中文，英文由 [_NyxStringsEn] 覆写。
abstract class NyxStrings {
  const NyxStrings();

  static const LocalizationsDelegate<NyxStrings> delegate =
      _NyxStringsDelegate();

  static const List<Locale> supportedLocales = [
    Locale('zh', 'CN'),
    Locale('en'),
  ];

  static Locale resolveLocale(Locale? deviceLocale, Iterable<Locale> _) {
    if (deviceLocale == null) return const Locale('zh', 'CN');
    return deviceLocale.languageCode.toLowerCase() == 'en'
        ? const Locale('en')
        : const Locale('zh', 'CN');
  }

  static NyxStrings of(BuildContext context) =>
      Localizations.of<NyxStrings>(context, NyxStrings) ??
      const _NyxStringsZh();

  bool get isEnglish;

  // 通用
  String get cancel;
  String get confirm;
  String get save;
  String get delete;
  String get retry;
  String get close;
  String get importLabel;
  String get settingsTitle;
  String get workshopTitle;
  String get charactersTitle;
  String get conversationsTitle;
  String get archivedTitle;

  // 设置页
  String get settingsLanguage;
  String get settingsLanguageSystem;
  String get settingsLanguageSystemDesc;
  String get settingsAppearance;
  String get settingsThemeMode;
  String get settingsThemeSystem;
  String get settingsThemeLight;
  String get settingsThemeDark;
  String get settingsSendKey;
  String get settingsSendKeyNewline;
  String get settingsSendKeyNewlineDesc;
  String get settingsSendKeyEnter;
  String get settingsSendKeyEnterDesc;
  String get settingsImmersiveMode;
  String get settingsImmersiveModeDesc;
  String get settingsSmoothPriority;
  String get settingsSmoothPriorityDesc;
  String get settingsCharacterExpressions;
  String get settingsCharacterExpressionsDesc;
  String get settingsConfirmations;
  String get settingsConfirmSend;
  String get settingsConfirmRegenerate;
  String get settingsConfirmDelete;
  String get settingsDataAndTools;
  String get settingsBackup;
  String get settingsTrash;
  String get settingsStorage;
  String get settingsUsageStats;
  String get settingsKernelDiagnosis;
  String get settingsOnboarding;
  String get settingsSaveFailed;

  // 对话页
  String get chatComposerHint;
  String get chatCurrentSession;
  String get chatSearchSessionsHint;
  String get chatNewSession;
  String get chatModel;
  String get chatPreset;
  String get chatWorldbook;
  String get chatAppearance;
  String get chatMemory;
  String get chatSearch;
  String get chatPersona;
  String get chatGroupMembers;
  String get chatVisualStudio;
  String get chatAutoImage;
  String get chatRegex;
  String get chatQuickPhrases;
  String get chatBookmarks;
  String get chatMoreResources;
  String get chatRestart;
  String get chatStats;

  // 工坊页
  String get workshopAppearanceAndPersona;
  String get workshopDefaultAppearance;
  String get workshopAssets;
  String get workshopResourceBackup;
  String get workshopExtensions;
  String get workshopImageGen;
  String get workshopPlugins;
}

final class _NyxStringsZh extends NyxStrings {
  const _NyxStringsZh();

  @override
  bool get isEnglish => false;

  @override
  String get cancel => '取消';
  @override
  String get confirm => '确定';
  @override
  String get save => '保存';
  @override
  String get delete => '删除';
  @override
  String get retry => '重试';
  @override
  String get close => '关闭';
  @override
  String get importLabel => '导入';
  @override
  String get settingsTitle => '设置';
  @override
  String get workshopTitle => '工坊';
  @override
  String get charactersTitle => '角色';
  @override
  String get conversationsTitle => '对话';
  @override
  String get archivedTitle => '已归档';

  @override
  String get settingsLanguage => '语言';
  @override
  String get settingsLanguageSystem => '跟随系统';
  @override
  String get settingsLanguageSystemDesc => '根据系统语言自动切换中文或英文';
  @override
  String get settingsAppearance => '外观与阅读';
  @override
  String get settingsThemeMode => '主题模式';
  @override
  String get settingsThemeSystem => '跟随系统';
  @override
  String get settingsThemeLight => '浅色';
  @override
  String get settingsThemeDark => '深色';
  @override
  String get settingsSendKey => '发送键';
  @override
  String get settingsSendKeyNewline => '回车换行';
  @override
  String get settingsSendKeyNewlineDesc => '点按发送按钮发送';
  @override
  String get settingsSendKeyEnter => '回车发送';
  @override
  String get settingsSendKeyEnterDesc => '回车键直接发送消息';
  @override
  String get settingsImmersiveMode => '沉浸模式';
  @override
  String get settingsImmersiveModeDesc => '隐藏系统状态栏与导航栏';
  @override
  String get settingsSmoothPriority => '流畅优先';
  @override
  String get settingsSmoothPriorityDesc => '降低背景模糊与动画开销以提升帧率';
  @override
  String get settingsCharacterExpressions => '角色表情';
  @override
  String get settingsCharacterExpressionsDesc => '对话中自动匹配并显示角色立绘表情';
  @override
  String get settingsConfirmations => '高影响操作确认';
  @override
  String get settingsConfirmSend => '发送前确认';
  @override
  String get settingsConfirmRegenerate => '重新生成前确认';
  @override
  String get settingsConfirmDelete => '删除前确认';
  @override
  String get settingsDataAndTools => '数据与工具';
  @override
  String get settingsBackup => '备份与恢复';
  @override
  String get settingsTrash => '回收站';
  @override
  String get settingsStorage => '存储统计';
  @override
  String get settingsUsageStats => '用量统计';
  @override
  String get settingsKernelDiagnosis => '内核诊断';
  @override
  String get settingsOnboarding => '重新查看引导';
  @override
  String get settingsSaveFailed => '设置未能写入本机';

  @override
  String get chatComposerHint => '输入对话或 *动作*...';
  @override
  String get chatCurrentSession => '当前会话';
  @override
  String get chatSearchSessionsHint => '搜索标题或角色';
  @override
  String get chatNewSession => '新建对话';
  @override
  String get chatModel => '模型';
  @override
  String get chatPreset => '预设';
  @override
  String get chatWorldbook => '世界书';
  @override
  String get chatAppearance => '外观';
  @override
  String get chatMemory => '长期记忆';
  @override
  String get chatSearch => '会话搜索';
  @override
  String get chatPersona => '人设';
  @override
  String get chatGroupMembers => '群聊成员';
  @override
  String get chatVisualStudio => '会话图像';
  @override
  String get chatAutoImage => '自动生成配图';
  @override
  String get chatRegex => '正则';
  @override
  String get chatQuickPhrases => '快捷短语';
  @override
  String get chatBookmarks => '会话书签';
  @override
  String get chatMoreResources => '更多资源';
  @override
  String get chatRestart => '重新开始';
  @override
  String get chatStats => '统计';

  @override
  String get workshopAppearanceAndPersona => '外观与人设';
  @override
  String get workshopDefaultAppearance => '默认外观';
  @override
  String get workshopAssets => '创作资产';
  @override
  String get workshopResourceBackup => '资源备份';
  @override
  String get workshopExtensions => '扩展';
  @override
  String get workshopImageGen => '图像生成';
  @override
  String get workshopPlugins => '插件';
}

final class _NyxStringsEn extends NyxStrings {
  const _NyxStringsEn();

  @override
  bool get isEnglish => true;

  @override
  String get cancel => 'Cancel';
  @override
  String get confirm => 'Confirm';
  @override
  String get save => 'Save';
  @override
  String get delete => 'Delete';
  @override
  String get retry => 'Retry';
  @override
  String get close => 'Close';
  @override
  String get importLabel => 'Import';
  @override
  String get settingsTitle => 'Settings';
  @override
  String get workshopTitle => 'Workshop';
  @override
  String get charactersTitle => 'Characters';
  @override
  String get conversationsTitle => 'Chats';
  @override
  String get archivedTitle => 'Archived';

  @override
  String get settingsLanguage => 'Language';
  @override
  String get settingsLanguageSystem => 'Follow System';
  @override
  String get settingsLanguageSystemDesc => 'Switch between Chinese and English automatically';
  @override
  String get settingsAppearance => 'Appearance & Reading';
  @override
  String get settingsThemeMode => 'Theme Mode';
  @override
  String get settingsThemeSystem => 'System';
  @override
  String get settingsThemeLight => 'Light';
  @override
  String get settingsThemeDark => 'Dark';
  @override
  String get settingsSendKey => 'Send Key';
  @override
  String get settingsSendKeyNewline => 'Enter for Newline';
  @override
  String get settingsSendKeyNewlineDesc => 'Tap send button to submit';
  @override
  String get settingsSendKeyEnter => 'Enter to Send';
  @override
  String get settingsSendKeyEnterDesc => 'Press Enter to send directly';
  @override
  String get settingsImmersiveMode => 'Immersive Mode';
  @override
  String get settingsImmersiveModeDesc => 'Hide system status and navigation bars';
  @override
  String get settingsSmoothPriority => 'Smooth Priority';
  @override
  String get settingsSmoothPriorityDesc => 'Reduce blur and animation overhead for higher FPS';
  @override
  String get settingsCharacterExpressions => 'Character Expressions';
  @override
  String get settingsCharacterExpressionsDesc => 'Automatically match and display character sprites';
  @override
  String get settingsConfirmations => 'Confirmations';
  @override
  String get settingsConfirmSend => 'Confirm before sending';
  @override
  String get settingsConfirmRegenerate => 'Confirm before regenerating';
  @override
  String get settingsConfirmDelete => 'Confirm before deleting';
  @override
  String get settingsDataAndTools => 'Data & Tools';
  @override
  String get settingsBackup => 'Backup & Restore';
  @override
  String get settingsTrash => 'Trash';
  @override
  String get settingsStorage => 'Storage';
  @override
  String get settingsUsageStats => 'Usage Stats';
  @override
  String get settingsKernelDiagnosis => 'Kernel Diagnostics';
  @override
  String get settingsOnboarding => 'Replay Onboarding';
  @override
  String get settingsSaveFailed => 'Failed to save settings locally';

  @override
  String get chatComposerHint => 'Type dialogue or *action*...';
  @override
  String get chatCurrentSession => 'Current Session';
  @override
  String get chatSearchSessionsHint => 'Search title or character';
  @override
  String get chatNewSession => 'New Chat';
  @override
  String get chatModel => 'Model';
  @override
  String get chatPreset => 'Preset';
  @override
  String get chatWorldbook => 'Worldbook';
  @override
  String get chatAppearance => 'Appearance';
  @override
  String get chatMemory => 'Memory';
  @override
  String get chatSearch => 'Search';
  @override
  String get chatPersona => 'Persona';
  @override
  String get chatGroupMembers => 'Group Members';
  @override
  String get chatVisualStudio => 'Session Visuals';
  @override
  String get chatAutoImage => 'Auto-generate Images';
  @override
  String get chatRegex => 'Regex';
  @override
  String get chatQuickPhrases => 'Quick Phrases';
  @override
  String get chatBookmarks => 'Bookmarks';
  @override
  String get chatMoreResources => 'More Resources';
  @override
  String get chatRestart => 'Restart';
  @override
  String get chatStats => 'Stats';

  @override
  String get workshopAppearanceAndPersona => 'Appearance & Persona';
  @override
  String get workshopDefaultAppearance => 'Default Appearance';
  @override
  String get workshopAssets => 'Assets';
  @override
  String get workshopResourceBackup => 'Resource Backup';
  @override
  String get workshopExtensions => 'Extensions';
  @override
  String get workshopImageGen => 'Image Generation';
  @override
  String get workshopPlugins => 'Plugins';
}

final class _NyxStringsDelegate extends LocalizationsDelegate<NyxStrings> {
  const _NyxStringsDelegate();

  @override
  bool isSupported(Locale locale) =>
      locale.languageCode == 'zh' || locale.languageCode == 'en';

  @override
  Future<NyxStrings> load(Locale locale) => SynchronousFuture<NyxStrings>(
    locale.languageCode == 'en' ? const _NyxStringsEn() : const _NyxStringsZh(),
  );

  @override
  bool shouldReload(_NyxStringsDelegate old) => false;
}
