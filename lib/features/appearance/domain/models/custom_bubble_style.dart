// 定义原生气泡的类型化覆盖，并将小范围 CSS 规则解析为纯数据。
final class CustomBubbleStyle {
  const CustomBubbleStyle._({
    this.backgroundColor,
    this.textColor,
    this.borderColor,
    this.radius,
  });

  final int? backgroundColor;
  final int? textColor;
  final int? borderColor;
  final double? radius;
}

final class CustomStyleDocument {
  const CustomStyleDocument._(this.source, this.style);

  static const empty = CustomStyleDocument._('', null);
  static const maxSourceLength = 2048;
  static const _properties = {
    'background-color',
    'color',
    'border-color',
    'border-radius',
  };
  static final _ruleStart = RegExp(r'\.msg-bubble[ \t\r\n\f]*\{');
  static final _hex = RegExp(r'#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{3})');
  static final _pixels = RegExp(r'([0-9]{1,2}(?:\.[0-9]{1,2})?)px');

  final String source;
  final CustomBubbleStyle? style;

  factory CustomStyleDocument.parse(String source) {
    if (source.length > maxSourceLength) {
      throw const FormatException('样式最多 2048 字符');
    }
    final rule = _trimSpace(source);
    if (rule.isEmpty) return empty;

    final start = _ruleStart.matchAsPrefix(rule);
    if (start == null || !rule.endsWith('}')) {
      throw const FormatException('只支持单个 .msg-bubble { … } 规则');
    }
    final body = rule.substring(start.end, rule.length - 1);
    // 取最后一个右括号再拒绝内部括号，确保不会忽略任何尾随内容或第二个规则。
    if (body.contains('{') || body.contains('}')) {
      throw const FormatException('只支持单个 .msg-bubble { … } 规则');
    }

    final declarations = body.split(';');
    final values = <String, String>{};
    for (final (index, declaration) in declarations.indexed) {
      if (index == declarations.length - 1 && _trimSpace(declaration).isEmpty) {
        break;
      }
      final colon = declaration.indexOf(':');
      if (colon < 0) {
        throw FormatException('第 ${index + 1} 条应写成“属性: 值”');
      }
      final property = _trimSpace(declaration.substring(0, colon));
      if (!_properties.contains(property)) {
        throw FormatException('第 ${index + 1} 条含有不支持的属性');
      }
      if (values.containsKey(property)) {
        throw FormatException('$property 不能重复');
      }
      values[property] = _trimSpace(declaration.substring(colon + 1));
    }

    return CustomStyleDocument._(
      source,
      values.isEmpty
          ? null
          : CustomBubbleStyle._(
              backgroundColor: _color(values, 'background-color'),
              textColor: _color(values, 'color'),
              borderColor: _color(values, 'border-color'),
              radius: _radius(values['border-radius']),
            ),
    );
  }

  static int? _color(Map<String, String> values, String property) {
    final value = values[property];
    if (value == null) return null;
    if (_hex.matchAsPrefix(value)?.end != value.length) {
      throw FormatException('$property 仅接受 #RGB 或 #RRGGBB');
    }
    final digits = value.length == 4
        ? '${value[1]}${value[1]}${value[2]}${value[2]}${value[3]}${value[3]}'
        : value.substring(1);
    return 0xff000000 | int.parse(digits, radix: 16);
  }

  static double? _radius(String? value) {
    if (value == null) return null;
    final match = _pixels.matchAsPrefix(value);
    if (match != null && match.end == value.length) {
      final radius = double.parse(match[1]!);
      if (radius <= 40) return radius;
    }
    throw const FormatException('border-radius 须为 0–40px，最多两位小数');
  }

  static String _trimSpace(String source) {
    var start = 0;
    var end = source.length;
    while (start < end && _isSpace(source.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _isSpace(source.codeUnitAt(end - 1))) {
      end--;
    }
    return source.substring(start, end);
  }

  static bool _isSpace(int code) =>
      code == 0x20 ||
      code == 0x09 ||
      code == 0x0a ||
      code == 0x0c ||
      code == 0x0d;
}
