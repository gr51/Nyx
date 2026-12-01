// 小手机卡片配置模型：联系人模板、头像、强调色、绑定变量键与自动注入开关，含开箱默认模板。

/// 卡片声明的联系人模板；头像与颜色只在配置中保存，界面按联系人 ID 查找。
final class PhoneContactSeed {
  const PhoneContactSeed({
    required this.id,
    required this.name,
    this.note = '',
    this.avatarLabel,
    this.avatarColor,
    this.online = true,
    this.variableKey,
    this.statusKey,
  });

  final String id;
  final String name;
  final String note;

  /// 头像上显示的短文字；缺省取名字首字。
  final String? avatarLabel;

  /// ARGB 颜色值；缺省跟随主题。
  final int? avatarColor;
  final bool online;

  /// 好感等数值变量的键，支持以点分隔的路径。
  final String? variableKey;

  /// 状态描述变量的键，支持以点分隔的路径。
  final String? statusKey;
}

final class PhoneConfig {
  const PhoneConfig({
    this.title = '小手机',
    this.ownerName = '我',
    this.accentColor,
    this.contacts = const [],
    this.autoInject = true,
    this.declared = true,
  });

  /// 无卡片配置时使用的模板：一个代表当前角色的联系人，模型输出新名字时自动补充联系人。
  static const fallback = PhoneConfig(
    contacts: [PhoneContactSeed(id: 'char', name: 'TA', note: '当前角色')],
    declared: false,
  );

  final String title;
  final String ownerName;

  /// ARGB 强调色；缺省使用主题强调色。
  final int? accentColor;
  final List<PhoneContactSeed> contacts;

  /// 是否把手机内的新消息和动态整理进下一轮提示词。
  final bool autoInject;

  /// 卡片是否显式声明了小手机；未声明且手机为空时不向提示词追加任何内容。
  final bool declared;

  PhoneContactSeed? seedFor(String contactId) {
    for (final seed in contacts) {
      if (seed.id == contactId) return seed;
    }
    return null;
  }
}
