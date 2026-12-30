// 定义消息翻译可选的常用目标语言，并按系统语言区域推断默认项。
final class TranslationLanguage {
  const TranslationLanguage({
    required this.code,
    required this.label,
    required this.promptName,
  });

  /// BCP 47 标签，用于持久化和比较。
  final String code;

  /// 以该语言自身书写的名称，供选择列表展示。
  final String label;

  /// 写入提示词的英文名称，减少模型对目标语言的误判。
  final String promptName;

  @override
  bool operator ==(Object other) =>
      other is TranslationLanguage && other.code == code;

  @override
  int get hashCode => code.hashCode;
}

abstract final class TranslationLanguages {
  static const simplifiedChinese = TranslationLanguage(
    code: 'zh-Hans',
    label: '简体中文',
    promptName: 'Simplified Chinese',
  );
  static const traditionalChinese = TranslationLanguage(
    code: 'zh-Hant',
    label: '繁體中文',
    promptName: 'Traditional Chinese',
  );
  static const english = TranslationLanguage(
    code: 'en',
    label: 'English',
    promptName: 'English',
  );

  static const all = <TranslationLanguage>[
    simplifiedChinese,
    traditionalChinese,
    english,
    TranslationLanguage(code: 'ja', label: '日本語', promptName: 'Japanese'),
    TranslationLanguage(code: 'ko', label: '한국어', promptName: 'Korean'),
    TranslationLanguage(code: 'fr', label: 'Français', promptName: 'French'),
    TranslationLanguage(code: 'de', label: 'Deutsch', promptName: 'German'),
    TranslationLanguage(code: 'es', label: 'Español', promptName: 'Spanish'),
    TranslationLanguage(
      code: 'pt',
      label: 'Português',
      promptName: 'Portuguese',
    ),
    TranslationLanguage(code: 'it', label: 'Italiano', promptName: 'Italian'),
    TranslationLanguage(code: 'ru', label: 'Русский', promptName: 'Russian'),
    TranslationLanguage(
      code: 'vi',
      label: 'Tiếng Việt',
      promptName: 'Vietnamese',
    ),
    TranslationLanguage(code: 'th', label: 'ไทย', promptName: 'Thai'),
    TranslationLanguage(
      code: 'id',
      label: 'Bahasa Indonesia',
      promptName: 'Indonesian',
    ),
    TranslationLanguage(code: 'ar', label: 'العربية', promptName: 'Arabic'),
  ];

  /// 按系统语言区域选择默认目标语言；无对应项时回落到简体中文。
  /// 中文按书写系统区分，未给出书写系统时台港澳地区视为繁体。
  static TranslationLanguage fromLocale({
    required String languageCode,
    String? scriptCode,
    String? countryCode,
  }) {
    final language = languageCode.toLowerCase();
    if (language == 'zh') {
      final script = scriptCode?.toLowerCase();
      final country = countryCode?.toUpperCase();
      final traditional =
          script == 'hant' ||
          (script == null && const {'TW', 'HK', 'MO'}.contains(country));
      return traditional ? traditionalChinese : simplifiedChinese;
    }
    for (final item in all) {
      if (item.code == language) return item;
    }
    return simplifiedChinese;
  }
}
