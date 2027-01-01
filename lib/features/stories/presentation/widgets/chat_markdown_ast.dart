// 基于标准 CommonMark/GFM AST 的消息渲染管线，统一处理未知 XML 包装去壳、排版块与代码/状态面板。
import 'package:flutter/services.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import 'chat_markdown_document.dart';

final _inlineHtmlImgPattern = RegExp(
  r'<img\s+([^<>]*)/?>',
  caseSensitive: false,
);
final _htmlAttrPattern = RegExp(
  r'''([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
);
final _cssPxDeclPattern = RegExp(
  r'([a-zA-Z-]+)\s*:\s*([0-9]+(?:\.[0-9]+)?)\s*(px|%)?',
);

const _markdownImageHeaders = <String, String>{
  'User-Agent':
      'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
  'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
};

class _InlineImageSpec {
  const _InlineImageSpec({
    required this.url,
    this.alt = '',
    this.width,
    this.height,
    this.circular = false,
    this.borderRadius,
    this.marginLeft = 0,
    this.marginRight = 0,
  });

  final String url;
  final String alt;
  final double? width;
  final double? height;
  final bool circular;
  final double? borderRadius;
  final double marginLeft;
  final double marginRight;

  bool get isAvatarLike {
    final maxDim = (width ?? 0) > (height ?? 0) ? (width ?? 0) : (height ?? 0);
    return maxDim > 0 && maxDim <= 96;
  }
}

_InlineImageSpec? _parseHtmlImgSpec(String attrsText) {
  String? src;
  var alt = '';
  String? style;
  double? attrWidth;
  double? attrHeight;

  for (final match in _htmlAttrPattern.allMatches(attrsText)) {
    final key = match.group(1)!.toLowerCase();
    final value = (match.group(2) ?? match.group(3) ?? match.group(4) ?? '')
        .trim();
    switch (key) {
      case 'src':
        src = value;
      case 'alt':
        alt = value;
      case 'style':
        style = value;
      case 'width':
        attrWidth = double.tryParse(value.replaceAll('px', '').trim());
      case 'height':
        attrHeight = double.tryParse(value.replaceAll('px', '').trim());
    }
  }

  final url = _validatedHttpsImageUrl(src);
  if (url == null) return null;

  var width = attrWidth;
  var height = attrHeight;
  var circular = false;
  double? borderRadius;
  var marginLeft = 0.0;
  var marginRight = 0.0;

  if (style != null && style.isNotEmpty) {
    for (final decl in style.split(';')) {
      final m = _cssPxDeclPattern.firstMatch(decl);
      if (m == null) continue;
      final prop = m.group(1)!.toLowerCase();
      final number = double.tryParse(m.group(2)!);
      final unit = (m.group(3) ?? '').toLowerCase();
      if (number == null || !number.isFinite || number < 0) continue;
      switch (prop) {
        case 'width':
          if (unit != '%') width = number;
        case 'height':
          if (unit != '%') height = number;
        case 'border-radius':
          if (unit == '%' && number >= 45) {
            circular = true;
          } else if (unit != '%') {
            borderRadius = number;
          }
        case 'margin-left':
          if (unit != '%') marginLeft = number.clamp(0, 24);
        case 'margin-right':
          if (unit != '%') marginRight = number.clamp(0, 24);
      }
    }
  }

  return _InlineImageSpec(
    url: url,
    alt: alt,
    width: width?.clamp(16, 480).toDouble(),
    height: height?.clamp(16, 480).toDouble(),
    circular: circular,
    borderRadius: borderRadius?.clamp(0, 48).toDouble(),
    marginLeft: marginLeft,
    marginRight: marginRight,
  );
}

String? _validatedHttpsImageUrl(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
    return null;
  }
  return uri.toString();
}

/// 匹配角色扮演正文中的中英文引号对白，不跨越换行，避免失配污染整段。
final _dialogueQuotePattern = RegExp(
  r'「[^「」\n]+」|『[^『』\n]+』|“[^“”\n]+”|"[^"\n]+"|（[^（）\n]+）|\([^()\n]+\)',
);

const _htmlTagWhitelist = <String>{
  'details',
  'summary',
  'style',
  'script',
  'div',
  'span',
  'p',
  'br',
  'hr',
  'pre',
  'code',
  'table',
  'thead',
  'tbody',
  'tr',
  'td',
  'th',
  'ul',
  'ol',
  'li',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'blockquote',
  'a',
  'img',
  'html',
  'head',
  'body',
  'section',
  'article',
  'header',
  'footer',
  'main',
  'nav',
  'aside',
  'form',
  'input',
  'button',
  'label',
  'select',
  'textarea',
  'iframe',
  'svg',
  'canvas',
  'strong',
  'em',
  'i',
  'b',
  'u',
  's',
  'del',
  'ins',
  'sub',
  'sup',
  'mark',
  'q',
  'small',
};

final _standaloneOpenTag = RegExp(
  r'^[ \t]*<([A-Za-z][A-Za-z0-9_:-]{1,31})(?:\s[^<>]{0,256})?>[ \t]*$',
);
final _standaloneCloseTag = RegExp(
  r'^[ \t]*</([A-Za-z][A-Za-z0-9_:-]{1,31})>[ \t]*$',
);
final _inlineSameLineTag = RegExp(
  r'^[ \t]*<([A-Za-z][A-Za-z0-9_:-]{1,31})(?:\s[^<>]{0,256})?>([ \t]*[^\n]*?)</\1>[ \t]*$',
  caseSensitive: false,
);
final _fenceLine = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');
final _rawHtmlGuard = RegExp(
  r'<!doctype\b|<html\b|<style\b|<script\b|<div\b|<table\b',
  caseSensitive: false,
);

/// 归一化后的消息分段：普通 Markdown 文本段或从未知 XML 信封中解出的阅读面板。
sealed class ChatMarkdownSegment {
  const ChatMarkdownSegment();
}

final class ChatMarkdownTextSegment extends ChatMarkdownSegment {
  const ChatMarkdownTextSegment(this.markdown);
  final String markdown;
}

final class ChatMarkdownPanelSegment extends ChatMarkdownSegment {
  const ChatMarkdownPanelSegment(this.content);
  final String content;
}

/// 剥离独占行、成对、非 HTML 白名单的未知 XML 包装标签（跳过围栏代码块内部）。
/// 若信封内仅包裹单个围栏块（如状态面板），输出为阅读面板分段；否则还原为普通 Markdown。
List<ChatMarkdownSegment> normalizeChatMarkdownSegments(String source) {
  final stripped = ChatMarkdownDocument.stripHtmlComments(source);
  final normalized = stripped.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  final segments = <ChatMarkdownSegment>[];
  final textBuffer = <String>[];

  void flushText() {
    if (textBuffer.isEmpty) return;
    final text = textBuffer.join('\n');
    textBuffer.clear();
    if (text.trim().isNotEmpty) {
      segments.add(ChatMarkdownTextSegment(text));
    }
  }

  String? activeFence;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final fenceMatch = _fenceLine.firstMatch(line);
    final marker = fenceMatch?.group(1);
    final info = fenceMatch?.group(2)?.trim() ?? '';

    if (activeFence != null) {
      textBuffer.add(line);
      if (marker != null &&
          marker.startsWith(activeFence[0]) &&
          marker.length >= activeFence.length &&
          info.isEmpty) {
        activeFence = null;
      }
      continue;
    }

    if (marker != null && (!marker.startsWith('`') || !info.contains('`'))) {
      activeFence = marker;
      textBuffer.add(line);
      continue;
    }

    final openMatch = _standaloneOpenTag.firstMatch(line);
    if (openMatch != null) {
      final tagName = openMatch.group(1)!;
      if (!_htmlTagWhitelist.contains(tagName.toLowerCase())) {
        final closeIndex = _findMatchingCloseLine(lines, i + 1, tagName);
        if (closeIndex != null) {
          final innerLines = lines.sublist(i + 1, closeIndex);
          final innerText = innerLines.join('\n');
          if (!_rawHtmlGuard.hasMatch(innerText)) {
            final singleFenced = _extractSingleFencedBody(innerLines);
            if (singleFenced != null) {
              flushText();
              if (singleFenced.trim().isNotEmpty) {
                segments.add(ChatMarkdownPanelSegment(singleFenced.trim()));
              }
            } else {
              // 普通内容去壳后继续交给 Markdown AST 解析。
              textBuffer.addAll(innerLines);
            }
            i = closeIndex;
            continue;
          }
        }
      }
    }

    final inlineMatch = _inlineSameLineTag.firstMatch(line);
    if (inlineMatch != null) {
      final tagName = inlineMatch.group(1)!;
      final inner = inlineMatch.group(2)!;
      if (!_htmlTagWhitelist.contains(tagName.toLowerCase()) &&
          !_rawHtmlGuard.hasMatch(inner)) {
        if (inner.trim().isNotEmpty) textBuffer.add(inner.trim());
        continue;
      }
    }
    textBuffer.add(line);
  }

  flushText();
  return segments;
}

int? _findMatchingCloseLine(List<String> lines, int start, String tagName) {
  final lowerTag = tagName.toLowerCase();
  String? innerFence;
  for (var j = start; j < lines.length; j++) {
    final line = lines[j];
    final fenceMatch = _fenceLine.firstMatch(line);
    final marker = fenceMatch?.group(1);
    final info = fenceMatch?.group(2)?.trim() ?? '';

    if (innerFence != null) {
      if (marker != null &&
          marker.startsWith(innerFence[0]) &&
          marker.length >= innerFence.length &&
          info.isEmpty) {
        innerFence = null;
      }
      continue;
    }

    if (marker != null && (!marker.startsWith('`') || !info.contains('`'))) {
      innerFence = marker;
      continue;
    }

    final closeMatch = _standaloneCloseTag.firstMatch(line);
    if (closeMatch != null && closeMatch.group(1)!.toLowerCase() == lowerTag) {
      return j;
    }
  }
  return null;
}

/// 判断行序列去空行后是否恰好构成一个完整围栏代码块，若是则返回其内部正文。
String? _extractSingleFencedBody(List<String> lines) {
  var first = 0;
  while (first < lines.length && lines[first].trim().isEmpty) {
    first++;
  }
  var last = lines.length - 1;
  while (last >= first && lines[last].trim().isEmpty) {
    last--;
  }
  if (last - first < 1) return null;

  final openMatch = _fenceLine.firstMatch(lines[first]);
  final openMarker = openMatch?.group(1);
  final openInfo = openMatch?.group(2)?.trim() ?? '';
  if (openMarker == null ||
      (openMarker.startsWith('`') && openInfo.contains('`'))) {
    return null;
  }

  final closeMatch = _fenceLine.firstMatch(lines[last]);
  final closeMarker = closeMatch?.group(1);
  final closeInfo = closeMatch?.group(2)?.trim() ?? '';
  if (closeMarker == null ||
      !closeMarker.startsWith(openMarker[0]) ||
      closeMarker.length < openMarker.length ||
      closeInfo.isNotEmpty) {
    return null;
  }

  // 确保中间没有提前闭合的围栏（避免把两段代码块误合为一个面板）。
  for (var k = first + 1; k < last; k++) {
    final midMatch = _fenceLine.firstMatch(lines[k]);
    final midMarker = midMatch?.group(1);
    final midInfo = midMatch?.group(2)?.trim() ?? '';
    if (midMarker != null &&
        midMarker.startsWith(openMarker[0]) &&
        midMarker.length >= openMarker.length &&
        midInfo.isEmpty) {
      return null;
    }
  }

  return lines.sublist(first + 1, last).join('\n');
}

/// 基于官方 `package:markdown` GFM AST 的聊天正文渲染器。
sealed class _ParsedMarkdownSegment {
  const _ParsedMarkdownSegment();
}

final class _ParsedPanelSegment extends _ParsedMarkdownSegment {
  const _ParsedPanelSegment(this.content);
  final String content;
}

final class _ParsedNodesSegment extends _ParsedMarkdownSegment {
  const _ParsedNodesSegment(this.nodes);
  final List<md.Node> nodes;
}

class ChatMarkdownAstView extends StatelessWidget {
  const ChatMarkdownAstView({
    super.key,
    required this.text,
    this.style,
    this.useSemanticTones = true,
  });

  static const maxCodeUnits = 65536;
  static const maxLines = 2048;
  static const _maxCacheEntries = 128;
  static final _parseCache = <String, List<_ParsedMarkdownSegment>>{};

  static List<_ParsedMarkdownSegment> _parseCached(String text) {
    final hit = _parseCache.remove(text);
    if (hit != null) {
      _parseCache[text] = hit;
      return hit;
    }
    final segments = normalizeChatMarkdownSegments(text);
    final document = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
    );
    final parsed = <_ParsedMarkdownSegment>[
      for (final segment in segments)
        switch (segment) {
          ChatMarkdownPanelSegment(:final content) => _ParsedPanelSegment(
            content,
          ),
          ChatMarkdownTextSegment(:final markdown) => _ParsedNodesSegment(
            document.parse(markdown),
          ),
        },
    ];
    if (_parseCache.length >= _maxCacheEntries) {
      _parseCache.remove(_parseCache.keys.first);
    }
    _parseCache[text] = parsed;
    return parsed;
  }

  final String text;
  final TextStyle? style;
  final bool useSemanticTones;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final baseStyle = style ?? DefaultTextStyle.of(context).style;
    if (text.length > maxCodeUnits || text.split('\n').length > maxLines) {
      return Text(text, style: baseStyle);
    }

    final parsed = _parseCached(text);
    if (parsed.isEmpty) {
      final stripped = ChatMarkdownDocument.stripHtmlComments(text).trim();
      if (stripped.isEmpty) return const SizedBox.shrink();
      return Text(stripped, style: baseStyle);
    }

    final blocks = <Widget>[];
    for (final segment in parsed) {
      switch (segment) {
        case _ParsedPanelSegment(:final content):
          blocks.add(_EnvelopePanel(content: content, style: baseStyle));
        case _ParsedNodesSegment(:final nodes):
          for (final node in nodes) {
            final widget = _buildBlockNode(context, node, baseStyle, nyx);
            if (widget != null) blocks.add(widget);
          }
      }
    }

    if (blocks.isEmpty) {
      return Text(text, style: baseStyle);
    }
    if (blocks.length == 1) return blocks.single;

    final gap = nyx.layoutMode == NyxLayoutMode.novel ? 11.0 : 8.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < blocks.length; i++) ...[
          if (i > 0) SizedBox(height: gap),
          blocks[i],
        ],
      ],
    );
  }

  Widget? _buildBlockNode(
    BuildContext context,
    md.Node node,
    TextStyle baseStyle,
    NyxTheme nyx,
  ) {
    if (node is md.Text) {
      final raw = node.text.trim();
      if (raw.isEmpty) return null;
      return Text.rich(
        _buildInlineSpans([node], baseStyle, nyx),
        style: baseStyle,
      );
    }
    if (node is! md.Element) return null;

    switch (node.tag) {
      case 'p':
        return Text.rich(
          _buildInlineSpans(node.children ?? const [], baseStyle, nyx),
          style: baseStyle,
        );
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        final level = int.tryParse(node.tag.substring(1)) ?? 3;
        final scale = switch (level) {
          1 => 1.32,
          2 => 1.2,
          3 => 1.1,
          _ => 1.02,
        };
        final headingStyle = baseStyle.copyWith(
          fontSize: (baseStyle.fontSize ?? 15) * scale,
          fontWeight: FontWeight.w600,
          height: 1.35,
          letterSpacing: level <= 2 ? -0.2 : 0,
        );
        return Padding(
          padding: EdgeInsets.only(top: level <= 2 ? 4 : 2),
          child: Text.rich(
            _buildInlineSpans(node.children ?? const [], headingStyle, nyx),
            style: headingStyle,
          ),
        );
      case 'hr':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Divider(
            height: 1,
            thickness: 0.75,
            color: nyx.border.withValues(alpha: 0.65),
          ),
        );
      case 'blockquote':
        final quoteStyle = useSemanticTones
            ? baseStyle.copyWith(color: nyx.muted)
            : baseStyle;
        final children = <Widget>[];
        for (final child in node.children ?? const <md.Node>[]) {
          final built = _buildBlockNode(context, child, quoteStyle, nyx);
          if (built != null) children.add(built);
        }
        if (children.isEmpty) return null;
        return Container(
          padding: const EdgeInsetsDirectional.only(start: 12),
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(
                color: useSemanticTones
                    ? nyx.accent
                    : (baseStyle.color ?? nyx.accent).withValues(alpha: 0.65),
                width: 2.5,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: children,
          ),
        );
      case 'ul':
      case 'ol':
        final ordered = node.tag == 'ol';
        final start = int.tryParse(node.attributes['start'] ?? '') ?? 1;
        final items = <Widget>[];
        var index = 0;
        for (final child in node.children ?? const <md.Node>[]) {
          if (child is md.Element && child.tag == 'li') {
            final marker = ordered ? '${start + index}.' : '•';
            index++;
            items.add(_buildListItem(context, child, marker, baseStyle, nyx));
          }
        }
        if (items.isEmpty) return null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: items,
        );
      case 'pre':
        final codeEl = (node.children ?? const <md.Node>[])
            .whereType<md.Element>()
            .firstWhere(
              (el) => el.tag == 'code',
              orElse: () => md.Element.text('code', node.textContent),
            );
        final langClass = codeEl.attributes['class'] ?? '';
        final language = langClass.startsWith('language-')
            ? langClass.substring('language-'.length).trim()
            : '';
        final codeText = codeEl.textContent.replaceFirst(RegExp(r'\n$'), '');
        return _CodeBlockCard(
          code: codeText,
          language: language,
          style: baseStyle,
        );
      case 'table':
        return _buildTable(context, node, baseStyle, nyx);
      default:
        final raw = node.textContent.trim();
        if (raw.isEmpty) return null;
        return Text.rich(
          _buildInlineSpans(node.children ?? [md.Text(raw)], baseStyle, nyx),
          style: baseStyle,
        );
    }
  }

  Widget _buildListItem(
    BuildContext context,
    md.Element item,
    String marker,
    TextStyle baseStyle,
    NyxTheme nyx,
  ) {
    final children = item.children ?? const <md.Node>[];
    final hasBlockChildren = children.any(
      (n) =>
          n is md.Element &&
          const {'p', 'ul', 'ol', 'blockquote', 'pre', 'table'}.contains(n.tag),
    );
    final Widget body;
    if (!hasBlockChildren) {
      body = Text.rich(
        _buildInlineSpans(children, baseStyle, nyx),
        style: baseStyle,
      );
    } else {
      final nested = <Widget>[];
      for (final child in children) {
        final built = _buildBlockNode(context, child, baseStyle, nyx);
        if (built != null) nested.add(built);
      }
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: nested,
      );
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: marker.length > 2 ? 26 : 18,
            child: Text(
              marker,
              style: baseStyle.copyWith(
                color: useSemanticTones ? nyx.muted : baseStyle.color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }

  Widget? _buildTable(
    BuildContext context,
    md.Element table,
    TextStyle baseStyle,
    NyxTheme nyx,
  ) {
    final rows = <({bool isHeader, List<md.Element> cells})>[];
    void collectRows(md.Element container, bool isHeader) {
      for (final child in container.children ?? const <md.Node>[]) {
        if (child is! md.Element) continue;
        if (child.tag == 'tr') {
          final cells = (child.children ?? const <md.Node>[])
              .whereType<md.Element>()
              .where((c) => c.tag == 'th' || c.tag == 'td')
              .toList();
          if (cells.isNotEmpty) {
            rows.add((isHeader: isHeader, cells: cells));
          }
        } else if (child.tag == 'thead') {
          collectRows(child, true);
        } else if (child.tag == 'tbody') {
          collectRows(child, false);
        }
      }
    }

    collectRows(table, false);
    if (rows.isEmpty) return null;
    final colCount = rows.fold<int>(
      0,
      (max, r) => r.cells.length > max ? r.cells.length : max,
    );
    if (colCount == 0) return null;
    final cellStyle = baseStyle.copyWith(
      fontSize: (baseStyle.fontSize ?? 15) * 0.9,
      height: 1.4,
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: nyx.border.withValues(alpha: 0.65),
            width: 0.75,
          ),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          primary: false,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder.symmetric(
              inside: BorderSide(
                color: nyx.border.withValues(alpha: 0.45),
                width: 0.6,
              ),
            ),
            children: [
              for (final row in rows)
                TableRow(
                  decoration: row.isHeader
                      ? BoxDecoration(
                          color: nyx.surfaceAlt.withValues(alpha: 0.75),
                        )
                      : null,
                  children: [
                    for (var c = 0; c < colCount; c++)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        child: c < row.cells.length
                            ? Text.rich(
                                _buildInlineSpans(
                                  row.cells[c].children ?? const [],
                                  row.isHeader
                                      ? cellStyle.copyWith(
                                          fontWeight: FontWeight.w600,
                                        )
                                      : cellStyle,
                                  nyx,
                                ),
                                style: row.isHeader
                                    ? cellStyle.copyWith(
                                        fontWeight: FontWeight.w600,
                                      )
                                    : cellStyle,
                              )
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  TextSpan _buildInlineSpans(
    List<md.Node> nodes,
    TextStyle baseStyle,
    NyxTheme nyx, {
    bool bold = false,
    bool italic = false,
    bool strike = false,
  }) {
    final children = <InlineSpan>[];

    void addText(String raw) {
      if (raw.isEmpty) return;
      if (_inlineHtmlImgPattern.hasMatch(raw)) {
        var cursor = 0;
        for (final match in _inlineHtmlImgPattern.allMatches(raw)) {
          if (match.start > cursor) {
            addText(raw.substring(cursor, match.start));
          }
          final spec = _parseHtmlImgSpec(match.group(1) ?? '');
          if (spec != null) {
            children.add(_buildImageSpan(spec, nyx));
          }
          cursor = match.end;
        }
        if (cursor < raw.length) {
          addText(raw.substring(cursor));
        }
        return;
      }
      final style = TextStyle(
        fontWeight: bold ? FontWeight.w700 : null,
        fontStyle: italic ? FontStyle.italic : null,
        decoration: strike ? TextDecoration.lineThrough : null,
        color: italic && !bold && useSemanticTones ? nyx.emColor : null,
      );
      if (useSemanticTones && !italic && _dialogueQuotePattern.hasMatch(raw)) {
        var cursor = 0;
        for (final match in _dialogueQuotePattern.allMatches(raw)) {
          if (match.start > cursor) {
            children.add(
              TextSpan(text: raw.substring(cursor, match.start), style: style),
            );
          }
          final matched = match.group(0)!;
          final isParenthetical =
              matched.startsWith('（') || matched.startsWith('(');
          children.add(
            TextSpan(
              text: matched,
              style: isParenthetical
                  ? style.copyWith(
                      color: nyx.emColor.withValues(alpha: 0.85),
                      fontStyle: FontStyle.italic,
                    )
                  : style.copyWith(
                      color: nyx.quoteColor,
                      fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                    ),
            ),
          );
          cursor = match.end;
        }
        if (cursor < raw.length) {
          children.add(TextSpan(text: raw.substring(cursor), style: style));
        }
        return;
      }
      children.add(TextSpan(text: raw, style: style));
    }

    for (final node in nodes) {
      if (node is md.Text) {
        addText(node.text);
        continue;
      }
      if (node is! md.Element) continue;
      switch (node.tag) {
        case 'strong':
        case 'b':
          children.add(
            _buildInlineSpans(
              node.children ?? const [],
              baseStyle,
              nyx,
              bold: true,
              italic: italic,
              strike: strike,
            ),
          );
        case 'em':
        case 'i':
          children.add(
            _buildInlineSpans(
              node.children ?? const [],
              baseStyle,
              nyx,
              bold: bold,
              italic: true,
              strike: strike,
            ),
          );
        case 'del':
        case 's':
          children.add(
            _buildInlineSpans(
              node.children ?? const [],
              baseStyle,
              nyx,
              bold: bold,
              italic: italic,
              strike: true,
            ),
          );
        case 'br':
          children.add(const TextSpan(text: '\n'));
        case 'code':
          children.add(
            TextSpan(
              text: node.textContent,
              style: TextStyle(
                fontFamily: 'monospace',
                backgroundColor: nyx.border.withValues(alpha: 0.34),
                fontWeight: bold ? FontWeight.w700 : null,
                fontStyle: italic ? FontStyle.italic : null,
              ),
            ),
          );
        case 'a':
          children.add(
            TextSpan(
              text: node.textContent,
              style: TextStyle(
                color: useSemanticTones ? nyx.accent : baseStyle.color,
                decoration: TextDecoration.underline,
              ),
            ),
          );
        case 'img':
          final url = _validatedHttpsImageUrl(node.attributes['src']);
          if (url != null) {
            children.add(
              _buildImageSpan(
                _InlineImageSpec(
                  url: url,
                  alt: node.attributes['alt'] ?? '',
                ),
                nyx,
              ),
            );
          }
        default:
          if (node.children != null && node.children!.isNotEmpty) {
            children.add(
              _buildInlineSpans(
                node.children!,
                baseStyle,
                nyx,
                bold: bold,
                italic: italic,
                strike: strike,
              ),
            );
          } else {
            addText(node.textContent);
          }
      }
    }
    return TextSpan(children: children);
  }

  WidgetSpan _buildImageSpan(_InlineImageSpec spec, NyxTheme nyx) {
    return WidgetSpan(
      alignment: spec.isAvatarLike
          ? PlaceholderAlignment.middle
          : PlaceholderAlignment.baseline,
      baseline: spec.isAvatarLike ? null : TextBaseline.alphabetic,
      child: _MarkdownNetworkImage(spec: spec, nyx: nyx),
    );
  }
}

class _MarkdownNetworkImage extends StatelessWidget {
  const _MarkdownNetworkImage({required this.spec, required this.nyx});

  final _InlineImageSpec spec;
  final NyxTheme nyx;

  @override
  Widget build(BuildContext context) {
    final isAvatar = spec.isAvatarLike;
    final width = spec.width ?? (isAvatar ? 36.0 : null);
    final height = spec.height ?? (isAvatar ? 36.0 : null);
    final radius = spec.circular
        ? BorderRadius.circular(999)
        : BorderRadius.circular(spec.borderRadius ?? (isAvatar ? 8 : 12));

    Widget placeholder(IconData icon) {
      return Container(
        width: width ?? 140,
        height: height ?? 96,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: nyx.surfaceAlt.withValues(alpha: 0.7),
          borderRadius: radius,
          border: Border.all(
            color: nyx.border.withValues(alpha: 0.5),
            width: 0.75,
          ),
        ),
        child: Icon(
          icon,
          size: isAvatar ? 16 : 22,
          color: nyx.muted.withValues(alpha: 0.7),
        ),
      );
    }

    final image = ClipRRect(
      borderRadius: radius,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: width ?? 320,
          maxHeight: height ?? 280,
        ),
        child: Image.network(
          spec.url,
          width: width,
          height: height,
          fit: isAvatar ? BoxFit.cover : BoxFit.contain,
          headers: _markdownImageHeaders,
          filterQuality: FilterQuality.medium,
          loadingBuilder: (context, child, progress) {
            if (progress == null) return child;
            return placeholder(Icons.image_outlined);
          },
          errorBuilder: (context, error, stackTrace) {
            return placeholder(Icons.broken_image_outlined);
          },
        ),
      ),
    );

    final left = spec.marginLeft;
    final right = spec.marginRight > 0
        ? spec.marginRight
        : (isAvatar ? 6.0 : 0.0);
    if (left == 0 && right == 0 && isAvatar) {
      return image;
    }
    return Padding(
      padding: EdgeInsets.only(
        left: left,
        right: right,
        top: isAvatar ? 2 : 6,
        bottom: isAvatar ? 2 : 6,
      ),
      child: image,
    );
  }
}

class _EnvelopePanel extends StatelessWidget {
  const _EnvelopePanel({required this.content, required this.style});

  final String content;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final panelStyle = style.copyWith(
      fontSize: (style.fontSize ?? 15) * 0.92,
      height: 1.55,
      color: nyx.text,
    );
    // 块级面板撑满可用宽度，与流式纯文本阶段的行宽保持一致。
    return SizedBox(
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isDark
              ? nyx.surfaceAlt.withValues(alpha: 0.72)
              : nyx.surfaceAlt.withValues(alpha: 0.52),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: nyx.border.withValues(alpha: isDark ? 0.65 : 0.6),
            width: 0.75,
          ),
          boxShadow: isDark
              ? null
              : [
                  BoxShadow(
                    color: nyx.text.withValues(alpha: 0.025),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: SelectionArea(child: Text(content, style: panelStyle)),
        ),
      ),
    );
  }
}

class _CodeBlockCard extends StatelessWidget {
  const _CodeBlockCard({
    required this.code,
    required this.language,
    required this.style,
  });

  final String code;
  final String language;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final isDark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark
            ? nyx.surfaceAlt.withValues(alpha: 0.72)
            : nyx.surfaceAlt.withValues(alpha: 0.48),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: nyx.border.withValues(alpha: isDark ? 0.65 : 0.6),
          width: 0.75,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 6, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    language.isEmpty
                        ? NyxStrings.tr(context, '代码', 'Code')
                        : language,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: nyx.muted,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: NyxStrings.tr(context, '复制代码', 'Copy code'),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 32,
                    height: 32,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () async {
                    final s = NyxStrings.of(context);
                    var copied = true;
                    try {
                      await Clipboard.setData(ClipboardData(text: code));
                    } on PlatformException {
                      copied = false;
                    } on MissingPluginException {
                      copied = false;
                    }
                    if (!context.mounted) return;
                    showNyxNotice(
                      context,
                      copied
                          ? s.text('代码已复制', 'Code copied')
                          : s.text('无法复制代码，请重试', 'Could not copy code'),
                      isError: !copied,
                    );
                  },
                  icon: Icon(
                    Icons.content_copy_rounded,
                    size: 15,
                    color: nyx.muted,
                  ),
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            thickness: 0.5,
            color: nyx.border.withValues(alpha: 0.45),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            primary: false,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: SelectionArea(
              child: Text(
                code,
                softWrap: false,
                style: style.copyWith(
                  color: nyx.text,
                  fontFamily: 'monospace',
                  fontSize: (style.fontSize ?? 15) * 0.9,
                  height: 1.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
