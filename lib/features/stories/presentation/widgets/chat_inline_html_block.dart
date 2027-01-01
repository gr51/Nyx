// 通用轻量级内联 HTML/CSS 块渲染器，用于呈现正则或角色卡生成的 flex 气泡、卡片与图文排布。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

const _inlineHtmlImageHeaders = <String, String>{
  'User-Agent':
      'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
  'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
};

const _maxInlineHtmlInputLength = 48000;
const _maxInlineHtmlNodes = 256;
const _maxInlineHtmlDepth = 16;

const _supportedTags = <String>{
  'div',
  'span',
  'p',
  'section',
  'article',
  'header',
  'footer',
  'blockquote',
  'img',
  'br',
  'hr',
  'b',
  'strong',
  'i',
  'em',
  'u',
  's',
  'del',
  'small',
};

const _voidTags = <String>{'img', 'br', 'hr'};

final _styledContainerStartPattern = RegExp(
  r'<(div|section|article|p)(?=\s)([^<>]*\sstyle\s*=[^<>]*)>',
  caseSensitive: false,
);

final _unsupportedTagPattern = RegExp(
  r'<(?:script|style|iframe|object|embed|svg|canvas|form|input|button|textarea|table|details)(?=[\s/>])',
  caseSensitive: false,
);

final _tagTokenPattern = RegExp(
  r'<!--[\s\S]*?-->|</?[a-zA-Z][a-zA-Z0-9-]*(?=[\s/>])[^<>]*>',
);

final _attrPattern = RegExp(
  r'''([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
);

final _fenceLinePattern = RegExp(r'^ {0,3}(`{3,}|~{3,})');

final _hexColorPattern = RegExp(r'#([0-9a-fA-F]{3,8})(?![0-9a-fA-F])');
final _rgbaColorPattern = RegExp(
  r'rgba?\(\s*([0-9]{1,3})\s*,\s*([0-9]{1,3})\s*,\s*([0-9]{1,3})(?:\s*,\s*([0-9]*\.?[0-9]+))?\s*\)',
  caseSensitive: false,
);
final _boxShadowPattern = RegExp(
  r'(-?[0-9.]+)(?:px)?\s+(-?[0-9.]+)(?:px)?(?:\s+([0-9.]+)(?:px)?)?(?:\s+(-?[0-9.]+)(?:px)?)?\s+((?:rgba?\([^)]+\)|#[0-9a-fA-F]{3,8}|[a-zA-Z]+))',
  caseSensitive: false,
);
final _numericEntityPattern = RegExp(r'&#(?:x([0-9a-fA-F]+)|([0-9]+));');

sealed class ChatInlineHtmlSegment {
  const ChatInlineHtmlSegment();
}

final class ChatInlineHtmlMarkdownSegment extends ChatInlineHtmlSegment {
  const ChatInlineHtmlMarkdownSegment(this.text);
  final String text;
}

final class ChatInlineHtmlNodeSegment extends ChatInlineHtmlSegment {
  const ChatInlineHtmlNodeSegment(this.node);
  final ChatInlineHtmlElement node;
}

sealed class ChatInlineHtmlNode {
  const ChatInlineHtmlNode();
}

final class ChatInlineHtmlText extends ChatInlineHtmlNode {
  const ChatInlineHtmlText(this.text);
  final String text;
}

final class ChatInlineHtmlElement extends ChatInlineHtmlNode {
  const ChatInlineHtmlElement({
    required this.tag,
    required this.attributes,
    required this.style,
    required this.children,
  });

  final String tag;
  final Map<String, String> attributes;
  final Map<String, String> style;
  final List<ChatInlineHtmlNode> children;
}

/// 扫描文本中带内联 `style="..."` 的轻量 HTML 容器块。
/// 仅在存在至少一个可安全解析的闭合容器时返回分段列表，否则返回 null 走原有 Markdown 管线。
List<ChatInlineHtmlSegment>? scanInlineStyledHtmlSegments(String source) {
  if (source.isEmpty ||
      source.length > _maxInlineHtmlInputLength ||
      !source.contains('<') ||
      !source.contains('style')) {
    return null;
  }

  final excludedRanges = _findCodeRanges(source);
  final segments = <ChatInlineHtmlSegment>[];
  var cursor = 0;
  var searchOffset = 0;
  var foundHtml = false;

  while (searchOffset < source.length) {
    final match = _styledContainerStartPattern.firstMatch(
      source.substring(searchOffset),
    );
    if (match == null) break;
    final absStart = searchOffset + match.start;
    if (_isInsideRanges(absStart, excludedRanges)) {
      searchOffset = absStart + 1;
      continue;
    }

    final parsed = _parseBalancedElement(source, absStart);
    if (parsed == null) {
      searchOffset = absStart + 1;
      continue;
    }

    if (absStart > cursor) {
      final before = source.substring(cursor, absStart);
      if (before.trim().isNotEmpty) {
        segments.add(ChatInlineHtmlMarkdownSegment(before));
      }
    }
    segments.add(ChatInlineHtmlNodeSegment(parsed.element));
    foundHtml = true;
    cursor = parsed.end;
    searchOffset = parsed.end;
  }

  if (!foundHtml) return null;

  if (cursor < source.length) {
    final after = source.substring(cursor);
    if (after.trim().isNotEmpty) {
      segments.add(ChatInlineHtmlMarkdownSegment(after));
    }
  }
  return segments;
}

List<({int start, int end})> _findCodeRanges(String source) {
  final ranges = <({int start, int end})>[];
  var offset = 0;
  String? fenceMarker;
  var fenceStart = 0;

  while (offset < source.length) {
    final nl = source.indexOf('\u000A', offset);
    final lineEnd = nl == -1 ? source.length : nl;
    final line = source.substring(offset, lineEnd);
    final fenceMatch = _fenceLinePattern.firstMatch(line);
    if (fenceMarker == null) {
      if (fenceMatch != null) {
        fenceMarker = fenceMatch.group(1)!;
        fenceStart = offset;
      } else {
        _collectInlineBackticks(line, offset, ranges);
      }
    } else if (fenceMatch != null) {
      final closing = fenceMatch.group(1)!;
      if (closing[0] == fenceMarker[0] &&
          closing.length >= fenceMarker.length &&
          line.substring(fenceMatch.end).trim().isEmpty) {
        ranges.add((start: fenceStart, end: lineEnd));
        fenceMarker = null;
      }
    }
    if (nl == -1) break;
    offset = nl + 1;
  }
  if (fenceMarker != null) {
    ranges.add((start: fenceStart, end: source.length));
  }
  return ranges;
}

void _collectInlineBackticks(
  String line,
  int lineOffset,
  List<({int start, int end})> ranges,
) {
  var index = 0;
  while (index < line.length) {
    if (line.codeUnitAt(index) != 0x60) {
      index++;
      continue;
    }
    var ticks = 1;
    while (index + ticks < line.length &&
        line.codeUnitAt(index + ticks) == 0x60) {
      ticks++;
    }
    final closer = '`' * ticks;
    final closeIndex = line.indexOf(closer, index + ticks);
    if (closeIndex == -1) {
      index += ticks;
      continue;
    }
    ranges.add((
      start: lineOffset + index,
      end: lineOffset + closeIndex + ticks,
    ));
    index = closeIndex + ticks;
  }
}

bool _isInsideRanges(int pos, List<({int start, int end})> ranges) {
  for (final range in ranges) {
    if (pos >= range.start && pos < range.end) return true;
    if (range.start > pos) break;
  }
  return false;
}

class _MutableElement {
  _MutableElement({
    required this.tag,
    required this.attributes,
    required this.style,
  });

  final String tag;
  final Map<String, String> attributes;
  final Map<String, String> style;
  final List<ChatInlineHtmlNode> children = <ChatInlineHtmlNode>[];

  ChatInlineHtmlElement freeze() => ChatInlineHtmlElement(
    tag: tag,
    attributes: attributes,
    style: style,
    children: List<ChatInlineHtmlNode>.unmodifiable(children),
  );
}

({ChatInlineHtmlElement element, int end})? _parseBalancedElement(
  String source,
  int start,
) {
  final stack = <_MutableElement>[];
  var cursor = start;
  var nodeCount = 0;

  for (final match in _tagTokenPattern.allMatches(source, start)) {
    final tokenStart = match.start;
    final tokenEnd = match.end;
    final raw = match.group(0)!;

    if (stack.isEmpty) {
      if (tokenStart != start) return null;
    } else if (tokenStart > cursor) {
      final rawText = source.substring(cursor, tokenStart);
      final decoded = _decodeHtmlEntities(rawText);
      if (decoded.isNotEmpty) {
        stack.last.children.add(ChatInlineHtmlText(decoded));
      }
    }

    cursor = tokenEnd;

    if (raw.startsWith('<!--')) continue;
    if (_unsupportedTagPattern.hasMatch(raw)) return null;

    final isClosing = raw.startsWith('</');
    final selfClosing = raw.endsWith('/>');
    final inner = raw.substring(
      isClosing ? 2 : 1,
      raw.length - (selfClosing ? 2 : 1),
    );
    final trimmed = inner.trim();
    if (trimmed.isEmpty) return null;
    final spaceIndex = trimmed.indexOf(RegExp(r'\s'));
    final tag = (spaceIndex == -1 ? trimmed : trimmed.substring(0, spaceIndex))
        .toLowerCase();
    if (!_supportedTags.contains(tag)) return null;

    if (isClosing) {
      if (stack.isEmpty || stack.last.tag != tag) return null;
      final completed = stack.removeLast().freeze();
      if (stack.isEmpty) {
        return (element: completed, end: tokenEnd);
      }
      stack.last.children.add(completed);
      continue;
    }

    nodeCount++;
    if (nodeCount > _maxInlineHtmlNodes || stack.length >= _maxInlineHtmlDepth) {
      return null;
    }

    final attrText = spaceIndex == -1 ? '' : trimmed.substring(spaceIndex + 1);
    final attrs = _parseAttributes(attrText);
    final style = _parseInlineStyle(attrs['style'] ?? '');
    final element = _MutableElement(tag: tag, attributes: attrs, style: style);

    if (selfClosing || _voidTags.contains(tag)) {
      final frozen = element.freeze();
      if (stack.isEmpty) {
        return (element: frozen, end: tokenEnd);
      }
      stack.last.children.add(frozen);
    } else {
      stack.add(element);
    }
  }

  return null;
}

Map<String, String> _parseAttributes(String attrText) {
  if (attrText.isEmpty) return const <String, String>{};
  final result = <String, String>{};
  for (final match in _attrPattern.allMatches(attrText)) {
    final key = match.group(1)!.toLowerCase();
    final value = (match.group(2) ?? match.group(3) ?? match.group(4) ?? '')
        .trim();
    result[key] = _decodeHtmlEntities(value);
  }
  return result;
}

Map<String, String> _parseInlineStyle(String styleText) {
  if (styleText.isEmpty) return const <String, String>{};
  final result = <String, String>{};
  for (final decl in styleText.split(';')) {
    final colon = decl.indexOf(':');
    if (colon <= 0) continue;
    final prop = decl.substring(0, colon).trim().toLowerCase();
    final value = decl.substring(colon + 1).trim();
    if (prop.isNotEmpty && value.isNotEmpty) {
      result[prop] = value;
    }
  }
  return result;
}

String _decodeHtmlEntities(String input) {
  if (!input.contains('&')) return input;
  var result = input
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
  result = result.replaceAllMapped(_numericEntityPattern, (match) {
    final hex = match.group(1);
    final dec = match.group(2);
    final codePoint = hex != null
        ? int.tryParse(hex, radix: 16)
        : int.tryParse(dec ?? '');
    if (codePoint == null || codePoint <= 0 || codePoint > 0x10FFFF) {
      return match.group(0)!;
    }
    return String.fromCharCode(codePoint);
  });
  return result;
}

class ChatInlineHtmlBlockView extends StatelessWidget {
  const ChatInlineHtmlBlockView({
    super.key,
    required this.node,
    this.baseStyle,
  });

  final ChatInlineHtmlElement node;
  final TextStyle? baseStyle;

  @override
  Widget build(BuildContext context) {
    final defaultStyle =
        baseStyle ??
        DefaultTextStyle.of(context).style.copyWith(
          color: context.nyx.text,
          height: 1.5,
        );
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        return _buildElement(
          context,
          node,
          inheritedStyle: defaultStyle,
          availableWidth: maxWidth,
          inFlexRow: false,
        );
      },
    );
  }
}

Widget _buildElement(
  BuildContext context,
  ChatInlineHtmlElement element, {
  required TextStyle inheritedStyle,
  required double availableWidth,
  required bool inFlexRow,
}) {
  final style = element.style;
  if ((style['display'] ?? '').toLowerCase() == 'none') {
    return const SizedBox.shrink();
  }

  if (element.tag == 'img') {
    return _buildImage(context, element);
  }
  if (element.tag == 'br') {
    return const SizedBox(height: 6);
  }
  if (element.tag == 'hr') {
    return Divider(
      height: 16,
      thickness: 1,
      color: context.nyx.border,
    );
  }

  final effectiveTextStyle = _mergeTextStyle(inheritedStyle, element);
  final margin = _parseBoxEdges(style, 'margin');
  final padding = _parseBoxEdges(style, 'padding');
  final background = _parseCssColor(
    style['background-color'] ?? style['background'],
  );
  final borderRadius = _parseBorderRadius(style['border-radius']);
  final border = _parseBorder(style['border']);
  final boxShadows = _parseBoxShadows(style['box-shadow']);
  final opacity = _parseOpacity(style['opacity']);
  final explicitWidth = _parseLength(style['width'], availableWidth);
  final maxWidth = _parseLength(style['max-width'], availableWidth);
  final minWidth = _parseLength(style['min-width'], availableWidth);
  final explicitHeight = _parseLength(style['height'], availableWidth);
  final textAlign = _parseTextAlign(style['text-align']);

  final innerAvailableWidth = _computeInnerWidth(
    availableWidth: availableWidth,
    explicitWidth: explicitWidth,
    maxWidth: maxWidth,
    padding: padding,
    margin: margin,
  );

  final display = (style['display'] ?? '').toLowerCase();
  final isFlex = display == 'flex' || display == 'inline-flex';
  final flexDirection = (style['flex-direction'] ?? 'row').toLowerCase();
  final isFlexRow = isFlex && !flexDirection.startsWith('column');
  final gap = _parsePx(style['gap']) ?? 0;

  Widget content;
  if (isFlex) {
    final childWidgets = _buildFlexChildren(
      context,
      element.children,
      inheritedStyle: effectiveTextStyle,
      availableWidth: innerAvailableWidth,
      isRow: isFlexRow,
      gap: gap,
    );
    if (isFlexRow) {
      content = Row(
        mainAxisAlignment: _parseMainAxisAlignment(style['justify-content']),
        crossAxisAlignment: _parseCrossAxisAlignment(style['align-items']),
        children: childWidgets,
      );
    } else {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: _parseMainAxisAlignment(style['justify-content']),
        crossAxisAlignment: _parseCrossAxisAlignment(style['align-items']),
        children: childWidgets,
      );
    }
  } else if (_hasBlockChild(element.children)) {
    final childWidgets = _buildBlockChildren(
      context,
      element.children,
      inheritedStyle: effectiveTextStyle,
      availableWidth: innerAvailableWidth,
      textAlign: textAlign,
    );
    content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: _columnAlignFromTextAlign(textAlign),
      children: childWidgets,
    );
  } else {
    final span = _buildInlineSpan(
      context,
      element.children,
      effectiveTextStyle,
    );
    content = Text.rich(
      span,
      textAlign: textAlign,
      softWrap: true,
    );
  }

  final hasDecoration =
      background != null ||
      border != null ||
      borderRadius != null ||
      (boxShadows != null && boxShadows.isNotEmpty);

  if (padding != EdgeInsets.zero || hasDecoration) {
    content = Container(
      padding: padding == EdgeInsets.zero ? null : padding,
      decoration: hasDecoration
          ? BoxDecoration(
              color: background,
              border: border,
              borderRadius: borderRadius,
              boxShadow: boxShadows,
            )
          : null,
      child: content,
    );
  }

  if (explicitWidth != null || explicitHeight != null) {
    content = SizedBox(
      width: explicitWidth,
      height: explicitHeight,
      child: content,
    );
  } else if (maxWidth != null || minWidth != null) {
    content = ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: minWidth ?? 0,
        maxWidth: maxWidth ?? double.infinity,
      ),
      child: content,
    );
  }

  if (margin != EdgeInsets.zero) {
    content = Padding(padding: margin, child: content);
  }

  if (opacity != null && opacity < 1) {
    content = Opacity(opacity: opacity.clamp(0.0, 1.0), child: content);
  }

  if (inFlexRow) {
    final flexGrow = _parseFlexGrow(style);
    if (flexGrow != null && flexGrow > 0) {
      return Expanded(flex: flexGrow, child: content);
    }
    final shrink = _parseFlexShrink(style['flex-shrink']);
    if (shrink != null && shrink == 0) {
      return content;
    }
    return Flexible(fit: FlexFit.loose, child: content);
  }

  return content;
}

List<Widget> _buildFlexChildren(
  BuildContext context,
  List<ChatInlineHtmlNode> children, {
  required TextStyle inheritedStyle,
  required double availableWidth,
  required bool isRow,
  required double gap,
}) {
  final widgets = <Widget>[];
  for (final child in children) {
    Widget? built;
    switch (child) {
      case ChatInlineHtmlText(:final text):
        final trimmed = text.trim();
        if (trimmed.isEmpty) continue;
        final textWidget = Text(trimmed, style: inheritedStyle, softWrap: true);
        built = isRow
            ? Flexible(fit: FlexFit.loose, child: textWidget)
            : textWidget;
      case ChatInlineHtmlElement():
        built = _buildElement(
          context,
          child,
          inheritedStyle: inheritedStyle,
          availableWidth: availableWidth,
          inFlexRow: isRow,
        );
    }
    if (gap > 0 && widgets.isNotEmpty) {
      widgets.add(isRow ? SizedBox(width: gap) : SizedBox(height: gap));
    }
    widgets.add(built);
  }
  return widgets;
}

List<Widget> _buildBlockChildren(
  BuildContext context,
  List<ChatInlineHtmlNode> children, {
  required TextStyle inheritedStyle,
  required double availableWidth,
  required TextAlign? textAlign,
}) {
  final widgets = <Widget>[];
  final inlineBuffer = <ChatInlineHtmlNode>[];

  void flushInline() {
    if (inlineBuffer.isEmpty) return;
    final span = _buildInlineSpan(context, inlineBuffer, inheritedStyle);
    inlineBuffer.clear();
    if (span.toPlainText().trim().isEmpty &&
        (span.children == null || span.children!.isEmpty)) {
      return;
    }
    widgets.add(Text.rich(span, textAlign: textAlign, softWrap: true));
  }

  for (final child in children) {
    if (child is ChatInlineHtmlElement && _isBlockElement(child)) {
      flushInline();
      widgets.add(
        _buildElement(
          context,
          child,
          inheritedStyle: inheritedStyle,
          availableWidth: availableWidth,
          inFlexRow: false,
        ),
      );
    } else {
      inlineBuffer.add(child);
    }
  }
  flushInline();
  return widgets;
}

bool _hasBlockChild(List<ChatInlineHtmlNode> children) {
  for (final child in children) {
    if (child is ChatInlineHtmlElement && _isBlockElement(child)) {
      return true;
    }
  }
  return false;
}

bool _isBlockElement(ChatInlineHtmlElement element) {
  final display = (element.style['display'] ?? '').toLowerCase();
  if (display == 'flex' || display == 'block' || display == 'inline-flex') {
    return true;
  }
  return switch (element.tag) {
    'div' ||
    'p' ||
    'section' ||
    'article' ||
    'header' ||
    'footer' ||
    'blockquote' ||
    'hr' => true,
    _ => false,
  };
}

TextSpan _buildInlineSpan(
  BuildContext context,
  List<ChatInlineHtmlNode> nodes,
  TextStyle style,
) {
  final spans = <InlineSpan>[];
  for (final node in nodes) {
    switch (node) {
      case ChatInlineHtmlText(:final text):
        if (text.isNotEmpty) {
          spans.add(TextSpan(text: text, style: style));
        }
      case ChatInlineHtmlElement():
        if (node.tag == 'br') {
          spans.add(TextSpan(text: '\u000A', style: style));
        } else if (node.tag == 'img') {
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _buildImage(context, node),
            ),
          );
        } else {
          final childStyle = _mergeTextStyle(style, node);
          spans.add(_buildInlineSpan(context, node.children, childStyle));
        }
    }
  }
  return TextSpan(style: style, children: spans);
}

Widget _buildImage(
  BuildContext context,
  ChatInlineHtmlElement element,
) {
  final url = _validatedImageUrl(element.attributes['src']);
  if (url == null) return const SizedBox.shrink();

  final style = element.style;
  final margin = _parseBoxEdges(style, 'margin');
  final width =
      _parsePx(style['width']) ??
      _parsePx(element.attributes['width']) ??
      36.0;
  final height =
      _parsePx(style['height']) ??
      _parsePx(element.attributes['height']) ??
      width;
  final clampedWidth = width.clamp(16.0, 320.0);
  final clampedHeight = height.clamp(16.0, 320.0);
  final radius = _parseImageBorderRadius(
    style['border-radius'],
    clampedWidth,
    clampedHeight,
  );
  final fit = _parseBoxFit(style['object-fit']);
  final nyx = context.nyx;

  Widget image = ClipRRect(
    borderRadius: radius,
    child: Image.network(
      url,
      width: clampedWidth,
      height: clampedHeight,
      fit: fit,
      headers: _inlineHtmlImageHeaders,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return Container(
          width: clampedWidth,
          height: clampedHeight,
          color: nyx.surfaceAlt,
        );
      },
      errorBuilder: (context, error, stackTrace) => Container(
        width: clampedWidth,
        height: clampedHeight,
        color: nyx.surfaceAlt,
        alignment: Alignment.center,
        child: Icon(
          Icons.person_rounded,
          size: (clampedWidth * 0.55).clamp(14.0, 28.0),
          color: nyx.muted,
        ),
      ),
    ),
  );

  if (margin != EdgeInsets.zero) {
    image = Padding(padding: margin, child: image);
  }

  return image;
}

String? _validatedImageUrl(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') return null;
  if (uri.host.isEmpty) return null;
  return uri.toString();
}

TextStyle _mergeTextStyle(
  TextStyle base,
  ChatInlineHtmlElement element,
) {
  var result = base;
  switch (element.tag) {
    case 'b' || 'strong':
      result = result.copyWith(fontWeight: FontWeight.w700);
    case 'i' || 'em':
      result = result.copyWith(fontStyle: FontStyle.italic);
    case 'u':
      result = result.copyWith(decoration: TextDecoration.underline);
    case 's' || 'del':
      result = result.copyWith(decoration: TextDecoration.lineThrough);
    case 'small':
      result = result.copyWith(fontSize: (base.fontSize ?? 15) * 0.85);
  }

  final style = element.style;
  final color = _parseCssColor(style['color']);
  if (color != null) result = result.copyWith(color: color);

  final fontSize = _parseFontSize(style['font-size'], base.fontSize ?? 15);
  if (fontSize != null) result = result.copyWith(fontSize: fontSize);

  final fontWeight = _parseFontWeight(style['font-weight']);
  if (fontWeight != null) result = result.copyWith(fontWeight: fontWeight);

  final fontStyle = (style['font-style'] ?? '').toLowerCase();
  if (fontStyle == 'italic') {
    result = result.copyWith(fontStyle: FontStyle.italic);
  } else if (fontStyle == 'normal') {
    result = result.copyWith(fontStyle: FontStyle.normal);
  }

  final lineHeight = _parseLineHeight(
    style['line-height'],
    result.fontSize ?? 15,
  );
  if (lineHeight != null) result = result.copyWith(height: lineHeight);

  final textDecoration = (style['text-decoration'] ?? '').toLowerCase();
  if (textDecoration.contains('underline')) {
    result = result.copyWith(decoration: TextDecoration.underline);
  } else if (textDecoration.contains('line-through')) {
    result = result.copyWith(decoration: TextDecoration.lineThrough);
  }

  return result;
}

double _computeInnerWidth({
  required double availableWidth,
  required double? explicitWidth,
  required double? maxWidth,
  required EdgeInsets padding,
  required EdgeInsets margin,
}) {
  var width = availableWidth - margin.horizontal;
  if (explicitWidth != null && explicitWidth < width) width = explicitWidth;
  if (maxWidth != null && maxWidth < width) width = maxWidth;
  width -= padding.horizontal;
  return width > 32 ? width : 32;
}

double? _parseLength(String? raw, double availableWidth) {
  if (raw == null) return null;
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.isEmpty || trimmed == 'auto' || trimmed == 'none') return null;
  if (trimmed.endsWith('%')) {
    final pct = double.tryParse(trimmed.substring(0, trimmed.length - 1).trim());
    if (pct == null || !pct.isFinite || pct < 0) return null;
    return availableWidth * (pct.clamp(0, 100) / 100.0);
  }
  return _parsePx(trimmed);
}

double? _parsePx(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.isEmpty) return null;
  if (trimmed == '0') return 0;
  if (trimmed.endsWith('px')) {
    final val = double.tryParse(trimmed.substring(0, trimmed.length - 2).trim());
    return val != null && val.isFinite ? val : null;
  }
  if (trimmed.endsWith('em') || trimmed.endsWith('rem')) {
    final suffixLen = trimmed.endsWith('rem') ? 3 : 2;
    final val = double.tryParse(
      trimmed.substring(0, trimmed.length - suffixLen).trim(),
    );
    return val != null && val.isFinite ? val * 15.0 : null;
  }
  final val = double.tryParse(trimmed);
  return val != null && val.isFinite ? val : null;
}

double? _parseFontSize(String? raw, double baseSize) {
  if (raw == null) return null;
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.endsWith('%')) {
    final pct = double.tryParse(trimmed.substring(0, trimmed.length - 1).trim());
    if (pct == null || !pct.isFinite || pct <= 0) return null;
    return (baseSize * pct / 100.0).clamp(10.0, 32.0);
  }
  if (trimmed.endsWith('em') && !trimmed.endsWith('rem')) {
    final em = double.tryParse(trimmed.substring(0, trimmed.length - 2).trim());
    if (em == null || !em.isFinite || em <= 0) return null;
    return (baseSize * em).clamp(10.0, 32.0);
  }
  final px = _parsePx(trimmed);
  if (px == null || px <= 0) return null;
  return px.clamp(10.0, 32.0);
}

double? _parseLineHeight(String? raw, double fontSize) {
  if (raw == null) return null;
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.isEmpty || trimmed == 'normal') return null;
  if (trimmed.endsWith('px')) {
    final px = _parsePx(trimmed);
    if (px == null || px <= 0 || fontSize <= 0) return null;
    return (px / fontSize).clamp(1.0, 2.6);
  }
  final ratio = double.tryParse(trimmed);
  if (ratio == null || !ratio.isFinite || ratio <= 0) return null;
  return ratio.clamp(1.0, 2.6);
}

FontWeight? _parseFontWeight(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim().toLowerCase();
  return switch (trimmed) {
    'bold' || '700' => FontWeight.w700,
    '800' => FontWeight.w800,
    '900' => FontWeight.w900,
    '600' || 'semibold' => FontWeight.w600,
    '500' || 'medium' => FontWeight.w500,
    'normal' || '400' => FontWeight.w400,
    '300' || 'light' => FontWeight.w300,
    _ => null,
  };
}

double? _parseOpacity(String? raw) {
  if (raw == null) return null;
  final val = double.tryParse(raw.trim());
  if (val == null || !val.isFinite) return null;
  return val.clamp(0.0, 1.0);
}

int? _parseFlexGrow(Map<String, String> style) {
  final grow = style['flex-grow'];
  if (grow != null) {
    final val = double.tryParse(grow.trim());
    if (val != null && val > 0) return val.round().clamp(1, 10);
  }
  final flex = style['flex'];
  if (flex != null) {
    final first = flex.trim().split(RegExp(r'\s+')).first;
    if (first == 'none') return 0;
    final val = double.tryParse(first);
    if (val != null && val > 0) return val.round().clamp(1, 10);
  }
  return null;
}

double? _parseFlexShrink(String? raw) {
  if (raw == null) return null;
  return double.tryParse(raw.trim());
}

EdgeInsets _parseBoxEdges(Map<String, String> style, String prefix) {
  var top = 0.0;
  var right = 0.0;
  var bottom = 0.0;
  var left = 0.0;

  final shorthand = style[prefix];
  if (shorthand != null) {
    final parts = shorthand
        .trim()
        .split(RegExp(r'\s+'))
        .map(_parsePx)
        .whereType<double>()
        .toList(growable: false);
    if (parts.length == 1) {
      top = right = bottom = left = parts[0];
    } else if (parts.length == 2) {
      top = bottom = parts[0];
      right = left = parts[1];
    } else if (parts.length == 3) {
      top = parts[0];
      right = left = parts[1];
      bottom = parts[2];
    } else if (parts.length >= 4) {
      top = parts[0];
      right = parts[1];
      bottom = parts[2];
      left = parts[3];
    }
  }

  top = _parsePx(style['$prefix-top']) ?? top;
  right = _parsePx(style['$prefix-right']) ?? right;
  bottom = _parsePx(style['$prefix-bottom']) ?? bottom;
  left = _parsePx(style['$prefix-left']) ?? left;

  return EdgeInsets.fromLTRB(
    left.clamp(0, 64),
    top.clamp(0, 64),
    right.clamp(0, 64),
    bottom.clamp(0, 64),
  );
}

BorderRadius? _parseBorderRadius(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.isEmpty) return null;
  if (trimmed.endsWith('%')) {
    final pct = double.tryParse(trimmed.substring(0, trimmed.length - 1).trim());
    if (pct != null && pct >= 45) return BorderRadius.circular(999);
    return null;
  }
  final parts = trimmed
      .split(RegExp(r'\s+'))
      .map(_parsePx)
      .whereType<double>()
      .toList(growable: false);
  if (parts.isEmpty) return null;
  if (parts.length == 1) {
    return BorderRadius.circular(parts[0].clamp(0, 64));
  }
  if (parts.length == 4) {
    return BorderRadius.only(
      topLeft: Radius.circular(parts[0].clamp(0, 64)),
      topRight: Radius.circular(parts[1].clamp(0, 64)),
      bottomRight: Radius.circular(parts[2].clamp(0, 64)),
      bottomLeft: Radius.circular(parts[3].clamp(0, 64)),
    );
  }
  return BorderRadius.circular(parts.first.clamp(0, 64));
}

BorderRadius _parseImageBorderRadius(
  String? raw,
  double width,
  double height,
) {
  if (raw == null) return BorderRadius.zero;
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.endsWith('%')) {
    final pct = double.tryParse(trimmed.substring(0, trimmed.length - 1).trim());
    if (pct != null && pct >= 45) {
      return BorderRadius.circular((width > height ? width : height) / 2);
    }
  }
  return _parseBorderRadius(raw) ?? BorderRadius.zero;
}

BoxBorder? _parseBorder(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.toLowerCase() == 'none') return null;
  final tokens = trimmed.split(RegExp(r'\s+'));
  var width = 1.0;
  Color? color;
  for (final token in tokens) {
    final px = _parsePx(token);
    if (px != null && px > 0) {
      width = px.clamp(0.5, 6.0);
      continue;
    }
    color ??= _parseCssColor(token);
  }
  color ??= _parseCssColor(trimmed);
  if (color == null) return null;
  return Border.all(color: color, width: width);
}

List<BoxShadow>? _parseBoxShadows(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.toLowerCase() == 'none') return null;
  final match = _boxShadowPattern.firstMatch(trimmed);
  if (match == null) return null;
  final dx = double.tryParse(match.group(1) ?? '') ?? 0;
  final dy = double.tryParse(match.group(2) ?? '') ?? 0;
  final blur = double.tryParse(match.group(3) ?? '') ?? 0;
  final spread = double.tryParse(match.group(4) ?? '') ?? 0;
  final color = _parseCssColor(match.group(5));
  if (color == null) return null;
  return <BoxShadow>[
    BoxShadow(
      color: color,
      offset: Offset(dx.clamp(-16, 16), dy.clamp(-16, 16)),
      blurRadius: blur.clamp(0, 24),
      spreadRadius: spread.clamp(-8, 8),
    ),
  ];
}

Color? _parseCssColor(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final rgbaMatch = _rgbaColorPattern.firstMatch(trimmed);
  if (rgbaMatch != null) {
    final red = int.tryParse(rgbaMatch.group(1)!)?.clamp(0, 255);
    final green = int.tryParse(rgbaMatch.group(2)!)?.clamp(0, 255);
    final blue = int.tryParse(rgbaMatch.group(3)!)?.clamp(0, 255);
    final alpha = double.tryParse(rgbaMatch.group(4) ?? '1')?.clamp(0.0, 1.0);
    if (red != null && green != null && blue != null && alpha != null) {
      return Color.fromRGBO(red, green, blue, alpha);
    }
  }

  final hexMatch = _hexColorPattern.firstMatch(trimmed);
  if (hexMatch != null) {
    final hex = hexMatch.group(1)!;
    if (hex.length == 3) {
      final expanded =
          'FF${hex[0]}${hex[0]}${hex[1]}${hex[1]}${hex[2]}${hex[2]}';
      final value = int.tryParse(expanded, radix: 16);
      if (value != null) return Color(value);
    } else if (hex.length == 6) {
      final value = int.tryParse('FF$hex', radix: 16);
      if (value != null) return Color(value);
    } else if (hex.length == 8) {
      final argb = '${hex.substring(6, 8)}${hex.substring(0, 6)}';
      final value = int.tryParse(argb, radix: 16);
      if (value != null) return Color(value);
    }
  }

  final lower = trimmed.toLowerCase();
  return switch (lower) {
    'white' => const Color(0xFFFFFFFF),
    'black' => const Color(0xFF000000),
    'transparent' => const Color(0x00000000),
    'red' => const Color(0xFFE53935),
    'green' => const Color(0xFF43A047),
    'blue' => const Color(0xFF1E88E5),
    'gray' || 'grey' => const Color(0xFF9E9E9E),
    _ => null,
  };
}

MainAxisAlignment _parseMainAxisAlignment(String? raw) {
  return switch ((raw ?? '').trim().toLowerCase()) {
    'flex-end' || 'end' || 'right' => MainAxisAlignment.end,
    'center' => MainAxisAlignment.center,
    'space-between' => MainAxisAlignment.spaceBetween,
    'space-around' => MainAxisAlignment.spaceAround,
    'space-evenly' => MainAxisAlignment.spaceEvenly,
    _ => MainAxisAlignment.start,
  };
}

CrossAxisAlignment _parseCrossAxisAlignment(String? raw) {
  return switch ((raw ?? '').trim().toLowerCase()) {
    'flex-end' || 'end' => CrossAxisAlignment.end,
    'center' => CrossAxisAlignment.center,
    'stretch' => CrossAxisAlignment.stretch,
    _ => CrossAxisAlignment.start,
  };
}

TextAlign? _parseTextAlign(String? raw) {
  return switch ((raw ?? '').trim().toLowerCase()) {
    'center' => TextAlign.center,
    'right' || 'end' => TextAlign.right,
    'left' || 'start' => TextAlign.left,
    'justify' => TextAlign.justify,
    _ => null,
  };
}

CrossAxisAlignment _columnAlignFromTextAlign(TextAlign? align) {
  return switch (align) {
    TextAlign.center => CrossAxisAlignment.center,
    TextAlign.right || TextAlign.end => CrossAxisAlignment.end,
    _ => CrossAxisAlignment.start,
  };
}

BoxFit _parseBoxFit(String? raw) {
  return switch ((raw ?? '').trim().toLowerCase()) {
    'contain' => BoxFit.contain,
    'fill' => BoxFit.fill,
    _ => BoxFit.cover,
  };
}
