// 静态识别需要前端沙箱或脚本运行时的 HTML 正则与结构化扩展，不执行导入内容。
final _frontendMarkup = RegExp(
  r'<!doctype\s+html\b|<(?:script|html|head|body|iframe|style|div|span|section|article|button|input|textarea|form|img|table|details|summary|svg|canvas|video|audio|link|p|br)\b',
  caseSensitive: false,
);

final _inlineEventHandler = RegExp(
  r'\bon[a-z]+\s*=',
  caseSensitive: false,
);

const _passiveExtensionKeys = {
  'depth_prompt',
  'fav',
  'talkativeness',
  'world',
  'regex_scripts',
  'nyx_character_variables',
  'nyxcard_native',
  'chub',
  'source_url',
  'character_book',
};

bool hasFrontendMarkup(String text) => _frontendMarkup.hasMatch(text);

bool hasFrontendRegex(Object? scripts) =>
    scripts is List &&
    scripts.any(
      (script) =>
          script is Map &&
          script['replaceString'] is String &&
          (hasFrontendMarkup(script['replaceString'] as String) ||
              _inlineEventHandler.hasMatch(script['replaceString'] as String)),
    );

/// 按通用结构判定外部卡片扩展是否包含前端正则、脚本列表或变量容器，不耦合具体生态键名。
bool hasCompatibilityExtensions(Object? value) {
  if (value is! Map) return false;
  if (hasFrontendRegex(value['regex_scripts'])) return true;
  for (final entry in value.entries) {
    final key = entry.key;
    if (key is! String || _passiveExtensionKeys.contains(key)) continue;
    if (_hasScriptOrVariableContainer(entry.value)) return true;
  }
  return false;
}

bool _hasScriptOrVariableContainer(Object? value) {
  if (value is List) {
    if (value.isEmpty) return false;
    var pairList = true;
    for (final item in value) {
      if (item is Map &&
          (item['content'] is String ||
              item['script'] is String ||
              item['code'] is String ||
              item['commands'] != null)) {
        return true;
      }
      if (item is! List || item.length != 2 || item.first is! String) {
        pairList = false;
      }
    }
    if (pairList) {
      for (final item in value) {
        final pair = item as List;
        final pairKey = pair.first as String;
        final pairValue = pair.last;
        if (pairKey == 'scripts' && pairValue is List && pairValue.isNotEmpty) {
          return true;
        }
        if (pairKey == 'variables' && pairValue is Map && pairValue.isNotEmpty) {
          return true;
        }
      }
    }
    return false;
  }
  if (value is! Map) return false;
  final scripts = value['scripts'];
  if (scripts is List && scripts.isNotEmpty) return true;
  final variables = value['variables'];
  if (variables is Map && variables.isNotEmpty) return true;
  final commands = value['commands'];
  if ((commands is List && commands.isNotEmpty) ||
      (commands is String && commands.trim().isNotEmpty)) {
    return true;
  }
  return false;
}
