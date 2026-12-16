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
  final helperScripts = value['tavern_helper_scripts'];
  if (helperScripts is List && helperScripts.isNotEmpty) return true;
  return _hasNonEmptyTavernHelper(value['tavern_helper']);
}

bool _hasNonEmptyTavernHelper(Object? helper) {
  if (helper is List) return helper.isNotEmpty;
  if (helper is! Map) return false;
  final scripts = helper['scripts'];
  if (scripts is List && scripts.isNotEmpty) return true;
  final variables = helper['variables'];
  if (variables is Map && variables.isNotEmpty) return true;
  for (final entry in helper.entries) {
    if (entry.key == 'scripts' || entry.key == 'variables') continue;
    final v = entry.value;
    if (v is List && v.isNotEmpty) return true;
    if (v is Map && v.isNotEmpty) return true;
    if (v is String && v.trim().isNotEmpty) return true;
    if (v is bool && v) return true;
  }
  return false;
}
