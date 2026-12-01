// 为翻译结果消息添加和识别统一的“〔译〕”开头标记。
abstract final class TranslationMarker {
  static const prefix = '〔译〕';

  /// 译文已带标记时不重复添加。
  static String mark(String translation) {
    final text = translation.trim();
    return text.startsWith(prefix) ? text : '$prefix$text';
  }

  static bool isTranslation(String text) => text.trimLeft().startsWith(prefix);
}
