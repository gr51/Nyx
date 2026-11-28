// 静态识别需要前端兼容能力的 HTML 正则与助手扩展，不执行导入内容。
final _frontendMarkup = RegExp(
  r'<!doctype\s+html\b|<(?:script|html|head|body|iframe|style|div|span|section|article|button|input|textarea|form|img|table|details|summary|svg|canvas|video|audio|link|p|br)\b',
  caseSensitive: false,
);

bool hasFrontendMarkup(String text) => _frontendMarkup.hasMatch(text);

bool hasFrontendRegex(Object? scripts) =>
    scripts is List &&
    scripts.any(
      (script) =>
          script is Map &&
          script['replaceString'] is String &&
          hasFrontendMarkup(script['replaceString'] as String),
    );

bool hasCompatibilityExtensions(Object? value) {
  if (value is! Map) return false;
  if (hasFrontendRegex(value['regex_scripts']) ||
      value.containsKey('xiaobaix-tasks') ||
      value.containsKey('rvr_update')) {
    return true;
  }
  final legacy = value['TavernHelper_scripts'];
  if (legacy is List && legacy.isNotEmpty) return true;
  return value['tavern_helper'] is Map || value['tavern_helper'] is List;
}
