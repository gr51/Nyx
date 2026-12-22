// 推断常见模型的默认上下文窗口，并从服务商超限响应中提取纯整型词元上限（不保留原始响应文本）。
import 'dart:math' as math;

/// 未显式配置上下文窗口时，后台自动压缩采用的保守软上限。
const int defaultAutoCompactionContextTokens = 128000;

/// 按常见模型 ID 推断默认上下文窗口（仅用于未手动设置上下文时的自动压缩阈值参考）。
int? inferModelContextTokens(String? modelId) {
  final raw = modelId?.trim().toLowerCase();
  if (raw == null || raw.isEmpty) return null;

  // 优先匹配模型名中显式标注的窗口后缀（如 -256k / -128k / -200k / -1m / -32k）。
  final explicitK = RegExp(r'(?:^|[-_/:@])(\d{2,4})k(?=$|[-_/:@.])').firstMatch(raw);
  if (explicitK != null) {
    final k = int.tryParse(explicitK.group(1)!);
    if (k != null && k >= 4 && k <= 2000) return k * 1000;
  }
  final explicitM = RegExp(r'(?:^|[-_/:@])([12])m(?=$|[-_/:@.])').firstMatch(raw);
  if (explicitM != null) {
    final m = int.tryParse(explicitM.group(1)!);
    if (m != null && m >= 1 && m <= 2) return m * 1000000;
  }

  // Gemini 1.5 / 2.x / 3.x
  if (raw.contains('gemini-2') ||
      raw.contains('gemini-3') ||
      raw.contains('gemini-1.5')) {
    return 1000000;
  }
  // Claude 3 / 3.5 / 3.7 / 4 / 5 系列
  if (raw.contains('claude')) {
    return 200000;
  }
  // OpenAI GPT-4.1 / GPT-5 / o3 / o4 / GPT-4o
  if (raw.contains('gpt-4.1') || raw.contains('gpt-5')) {
    return 256000;
  }
  if (raw.contains('o3') || raw.contains('o4') || raw.contains('o1')) {
    return 200000;
  }
  if (raw.contains('gpt-4o') || raw.contains('gpt-4-turbo')) {
    return 128000;
  }
  // Qwen3 / Kimi K2 / MiniMax / GLM-4.5+ / Doubao 常见 256k 或 128k 档位
  if (raw.contains('kimi-k2') ||
      raw.contains('moonshot-v1-256k') ||
      raw.contains('qwen3-coder') ||
      raw.contains('qwen3-max') ||
      raw.contains('qwen3-235b') ||
      raw.contains('qwen-plus') ||
      raw.contains('qwen-long') ||
      raw.contains('minimax-m2') ||
      raw.contains('doubao-1.5-pro-256k') ||
      raw.contains('seed-1.6') ||
      raw.contains('glm-4.5') ||
      raw.contains('glm-4.6') ||
      raw.contains('glm-4.7')) {
    return 256000;
  }
  if (raw.contains('deepseek') ||
      raw.contains('qwen') ||
      raw.contains('glm-4') ||
      raw.contains('grok') ||
      raw.contains('llama-3') ||
      raw.contains('llama-4') ||
      raw.contains('mistral') ||
      raw.contains('kimi') ||
      raw.contains('minimax') ||
      raw.contains('doubao') ||
      raw.contains('yi-')) {
    return 128000;
  }
  return null;
}

final _contextOverflowPatterns = <RegExp>[
  RegExp(r'context_length_exceeded', caseSensitive: false),
  RegExp(r'maximum context length', caseSensitive: false),
  RegExp(r'context\s*(?:window|length|size|limit)\b', caseSensitive: false),
  RegExp(r'prompt\s+is\s+too\s+long', caseSensitive: false),
  RegExp(r'input\s+(?:is\s+too\s+long|length\b.*\bexceed)', caseSensitive: false),
  RegExp(r'exceeds?\s+the\s+maximum\s+(?:number\s+of\s+)?tokens?', caseSensitive: false),
  RegExp(r'too\s+many\s+(?:input\s+)?tokens?', caseSensitive: false),
  RegExp(r'token\s+(?:count|length)\b.*\b(?:exceeds?|limit|maximum)', caseSensitive: false),
  RegExp(r'max(?:imum)?\s+(?:prompt|input|context)\s+tokens?', caseSensitive: false),
  RegExp(r'range\s+of\s+input\s+length', caseSensitive: false),
  RegExp(r'上下文(?:长度|窗口)?(?:超限|超出|过长)', caseSensitive: false),
];

final _reportedLimitPatterns = <RegExp>[
  RegExp(
    r'(?:maximum\s+context\s+length|context\s+(?:length|window|limit)|max(?:imum)?\s+(?:prompt|input|context)?\s*tokens?|limit\s+of|at\s+most|up\s+to)\s*(?:is|=|:|of)?\s*([\d,]{4,9})\s*(?:tokens?)?',
    caseSensitive: false,
  ),
  RegExp(
    r'([\d,]{4,9})\s*tokens?\s*(?:maximum|max|limit)',
    caseSensitive: false,
  ),
  RegExp(
    r'exceeds?\s+(?:the\s+)?(?:limit|maximum)\s*(?:of\s*)?([\d,]{4,9})',
    caseSensitive: false,
  ),
];

/// 判断服务商错误体是否表示上下文词元超限，并提取报告的整型上限（不返回原文）。
({bool isOverflow, int? reportedLimit}) inspectContextOverflowError(
  String errorText, {
  required int statusCode,
}) {
  if (statusCode == 413) {
    return (isOverflow: true, reportedLimit: _extractLimit(errorText));
  }
  if (errorText.isEmpty) {
    return (isOverflow: false, reportedLimit: null);
  }
  final matched = _contextOverflowPatterns.any(
    (pattern) => pattern.hasMatch(errorText),
  );
  if (!matched) {
    return (isOverflow: false, reportedLimit: null);
  }
  return (isOverflow: true, reportedLimit: _extractLimit(errorText));
}

int? _extractLimit(String text) {
  int? best;
  for (final pattern in _reportedLimitPatterns) {
    for (final match in pattern.allMatches(text)) {
      final raw = match.group(1)?.replaceAll(',', '');
      final value = raw == null ? null : int.tryParse(raw);
      if (value != null && value >= 2048 && value <= 2000000) {
        best = best == null ? value : math.min(best, value);
      }
    }
  }
  return best;
}
