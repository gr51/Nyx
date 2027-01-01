// 聊天正文阅读布局、折叠卡与历史状态栏加载组件。
part of 'chat_markdown_body.dart';

final class _HtmlSourceChunk {
  const _HtmlSourceChunk(this.text, {this.fenced = false, this.code = false});

  final String text;
  final bool fenced;
  final bool code;
}

final class _ReadingDetail {
  const _ReadingDetail({
    required this.start,
    required this.end,
    required this.summary,
    required this.body,
    this.style,
  });

  final int start;
  final int end;
  final String summary;
  final String body;
  final _DetailStyle? style;
}

final class _DetailStyle {
  const _DetailStyle({
    this.backgroundColor,
    this.gradientColors,
    this.borderColor,
    this.borderWidth,
    this.borderRadius,
    this.titleColor,
    this.titleBold = false,
    this.titleLetterSpacing,
    this.bodyColor,
    this.dividerColor,
    this.fontSize,
    this.lineHeight,
    this.serif = false,
    this.maxBodyHeight,
  });

  final Color? backgroundColor;
  final List<Color>? gradientColors;
  final Color? borderColor;
  final double? borderWidth;
  final double? borderRadius;
  final Color? titleColor;
  final bool titleBold;
  final double? titleLetterSpacing;
  final Color? bodyColor;
  final Color? dividerColor;
  final double? fontSize;
  final double? lineHeight;
  final bool serif;
  final double? maxBodyHeight;

  bool get isEmpty =>
      backgroundColor == null &&
      gradientColors == null &&
      borderColor == null &&
      borderRadius == null &&
      titleColor == null &&
      !titleBold &&
      titleLetterSpacing == null &&
      bodyColor == null &&
      dividerColor == null &&
      fontSize == null &&
      lineHeight == null &&
      !serif &&
      maxBodyHeight == null;

  TextStyle bodyTextStyle(TextStyle base) => base.copyWith(
    color: bodyColor ?? base.color,
    fontSize: fontSize ?? base.fontSize,
    height: lineHeight ?? base.height,
    fontFamily: serif ? 'serif' : base.fontFamily,
  );

  static final _styleAttr = RegExp(
    r'''style\s*=\s*(?:"([^"]*)"|'([^']*)')''',
    caseSensitive: false,
  );
  static final _styledSpan = RegExp(
    r'''<span\b[^>]*style\s*=\s*(?:"([^"]*)"|'([^']*)')[^>]*>''',
    caseSensitive: false,
  );
  static final _leadingStyledDiv = RegExp(
    r'''^\s*<div\b[^>]*style\s*=\s*(?:"([^"]*)"|'([^']*)')[^>]*>''',
    caseSensitive: false,
  );
  static final _hexColor = RegExp(r'#([0-9a-fA-F]{3,8})\b');
  static final _rgbaColor = RegExp(
    r'rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})(?:\s*,\s*([0-9]*\.?[0-9]+))?\s*\)',
    caseSensitive: false,
  );

  static _DetailStyle? parse({
    required String openTag,
    required String? summaryHtml,
    required String rawBody,
  }) {
    final detailsCss = _parseDeclarations(_extractStyle(openTag));
    final summaryCss = summaryHtml == null
        ? const <String, String>{}
        : _parseDeclarations(_extractStyle(summaryHtml));
    final spanMatch = summaryHtml == null
        ? null
        : _styledSpan.firstMatch(summaryHtml);
    final spanCss = spanMatch == null
        ? const <String, String>{}
        : _parseDeclarations(spanMatch.group(1) ?? spanMatch.group(2) ?? '');
    final divMatch = _leadingStyledDiv.firstMatch(rawBody);
    final divCss = divMatch == null
        ? const <String, String>{}
        : _parseDeclarations(divMatch.group(1) ?? divMatch.group(2) ?? '');

    if (detailsCss.isEmpty &&
        summaryCss.isEmpty &&
        spanCss.isEmpty &&
        divCss.isEmpty) {
      return null;
    }

    final bgRaw = detailsCss['background'] ?? detailsCss['background-color'];
    List<Color>? gradientColors;
    Color? backgroundColor;
    if (bgRaw != null) {
      if (bgRaw.toLowerCase().contains('linear-gradient')) {
        final stops = _extractAllColors(bgRaw);
        if (stops.length >= 2) gradientColors = stops;
      } else {
        backgroundColor = _parseColor(bgRaw);
      }
    }

    final borderRaw = detailsCss['border'];
    final borderColor =
        _parseColor(detailsCss['border-color']) ?? _parseColor(borderRaw);
    final borderWidth = _parsePx(borderRaw);
    final borderRadius = _parsePx(detailsCss['border-radius']);
    final fontSize = _parsePx(detailsCss['font-size']);
    final lineHeight = _parseNumber(detailsCss['line-height']);
    final fontFamily = detailsCss['font-family']?.toLowerCase() ?? '';
    final serif =
        fontFamily.contains('serif') ||
        fontFamily.contains('kaiti') ||
        fontFamily.contains('楷体') ||
        fontFamily.contains('songti');

    final detailsColor = _parseColor(detailsCss['color']);
    final titleColor =
        _parseColor(spanCss['color']) ??
        _parseColor(summaryCss['color']) ??
        detailsColor;
    final weightRaw =
        (spanCss['font-weight'] ?? summaryCss['font-weight'] ?? '')
            .toLowerCase();
    final titleBold =
        weightRaw == 'bold' || (int.tryParse(weightRaw) ?? 400) >= 600;
    final titleLetterSpacing = _parseLetterSpacing(
      spanCss['letter-spacing'] ?? summaryCss['letter-spacing'],
      fontSize ?? 13.0,
    );

    final bodyColor = _parseColor(divCss['color']) ?? detailsColor;
    final dividerColor = _parseColor(divCss['border-top']);
    final maxBodyHeight = _parsePx(divCss['max-height']);

    final style = _DetailStyle(
      backgroundColor: backgroundColor,
      gradientColors: gradientColors,
      borderColor: borderColor,
      borderWidth: borderWidth,
      borderRadius: borderRadius,
      titleColor: titleColor,
      titleBold: titleBold,
      titleLetterSpacing: titleLetterSpacing,
      bodyColor: bodyColor,
      dividerColor: dividerColor,
      fontSize: fontSize,
      lineHeight: lineHeight,
      serif: serif,
      maxBodyHeight: maxBodyHeight,
    );
    return style.isEmpty ? null : style;
  }

  static String _extractStyle(String tag) {
    final match = _styleAttr.firstMatch(tag);
    return match?.group(1) ?? match?.group(2) ?? '';
  }

  static Map<String, String> _parseDeclarations(String css) {
    if (css.trim().isEmpty) return const {};
    final map = <String, String>{};
    for (final part in css.split(';')) {
      final colon = part.indexOf(':');
      if (colon <= 0) continue;
      final key = part.substring(0, colon).trim().toLowerCase();
      final value = part.substring(colon + 1).trim();
      if (key.isNotEmpty && value.isNotEmpty) map[key] = value;
    }
    return map;
  }

  static List<Color> _extractAllColors(String raw) {
    final colors = <Color>[];
    for (final match in _hexColor.allMatches(raw)) {
      final color = _parseHex(match.group(1)!);
      if (color != null) colors.add(color);
    }
    if (colors.length < 2) {
      for (final match in _rgbaColor.allMatches(raw)) {
        final color = _parseRgbaMatch(match);
        if (color != null) colors.add(color);
      }
    }
    return colors;
  }

  static Color? _parseColor(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final rgba = _rgbaColor.firstMatch(raw);
    if (rgba != null) return _parseRgbaMatch(rgba);
    final hex = _hexColor.firstMatch(raw);
    if (hex != null) return _parseHex(hex.group(1)!);
    return null;
  }

  static Color? _parseRgbaMatch(RegExpMatch match) {
    final r = int.tryParse(match.group(1)!);
    final g = int.tryParse(match.group(2)!);
    final b = int.tryParse(match.group(3)!);
    if (r == null || g == null || b == null) return null;
    final a = match.group(4) == null
        ? 1.0
        : (double.tryParse(match.group(4)!) ?? 1.0).clamp(0.0, 1.0);
    return Color.fromRGBO(r.clamp(0, 255), g.clamp(0, 255), b.clamp(0, 255), a);
  }

  static Color? _parseHex(String hex) {
    if (hex.length == 3) {
      final expanded = '${hex[0]}${hex[0]}${hex[1]}${hex[1]}${hex[2]}${hex[2]}';
      final value = int.tryParse(expanded, radix: 16);
      return value == null ? null : Color(0xFF000000 | value);
    }
    if (hex.length == 6) {
      final value = int.tryParse(hex, radix: 16);
      return value == null ? null : Color(0xFF000000 | value);
    }
    if (hex.length == 8) {
      final rgb = int.tryParse(hex.substring(0, 6), radix: 16);
      final alpha = int.tryParse(hex.substring(6, 8), radix: 16);
      if (rgb == null || alpha == null) return null;
      return Color((alpha << 24) | rgb);
    }
    return null;
  }

  static double? _parsePx(String? raw) {
    if (raw == null) return null;
    final match = RegExp(
      r'([0-9]*\.?[0-9]+)\s*px',
      caseSensitive: false,
    ).firstMatch(raw);
    return match == null ? null : double.tryParse(match.group(1)!);
  }

  static double? _parseNumber(String? raw) {
    if (raw == null) return null;
    final value = double.tryParse(raw.trim());
    return value != null && value > 0 && value < 10 ? value : null;
  }

  static double? _parseLetterSpacing(String? raw, double fontSize) {
    if (raw == null) return null;
    final em = RegExp(
      r'([0-9]*\.?[0-9]+)\s*em',
      caseSensitive: false,
    ).firstMatch(raw);
    if (em != null) {
      final value = double.tryParse(em.group(1)!);
      return value == null ? null : value * fontSize;
    }
    return _parsePx(raw);
  }
}

final class _ReadingLayout {
  const _ReadingLayout({required this.details, required this.languages});

  final List<_ReadingDetail> details;
  final List<String> languages;

  // 与既有 Markdown 解析器使用相同的围栏缩进、长度和信息串规则。
  static final _fencePattern = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');
  static final _detailTokens = RegExp(
    r'</?details(?:\s[^<>]*)?>|`+',
    caseSensitive: false,
  );
  static final _summaryPattern = RegExp(
    r'^\s*<summary(?:\s[^<>]*)?>([\s\S]*?)</summary\s*>',
    caseSensitive: false,
  );

  static _ReadingLayout scan(String text, {required bool allowDetails}) {
    const empty = _ReadingLayout(details: [], languages: []);
    if (text.length > ChatMarkdownDocument.maxCodeUnits) return empty;
    final lines = text.split('\n');
    if (lines.length > ChatMarkdownDocument.maxLines) return empty;
    final details = <_ReadingDetail>[];
    final languages = <String>[];
    final fencedRanges = <({int start, int end})>[];
    String? fence;
    int? fenceStart;
    var offset = 0;
    for (final sourceLine in lines) {
      final line = sourceLine.endsWith('\r')
          ? sourceLine.substring(0, sourceLine.length - 1)
          : sourceLine;
      final lineEnd = offset + sourceLine.length;
      final fenceMatch = _fencePattern.firstMatch(line);
      final marker = fenceMatch?.group(1);
      final info = fenceMatch?.group(2)?.trim() ?? '';
      final validFence =
          marker != null && (!marker.startsWith('`') || !info.contains('`'));
      if (fence != null) {
        if (marker != null &&
            marker.startsWith(fence[0]) &&
            marker.length >= fence.length &&
            info.isEmpty) {
          fencedRanges.add((start: fenceStart!, end: lineEnd));
          fence = null;
          fenceStart = null;
        }
      } else if (validFence) {
        fence = marker;
        fenceStart = offset;
        languages.add(info.isEmpty ? '代码' : info.split(RegExp(r'\s+')).first);
      }
      offset = lineEnd + 1;
    }
    if (fence != null && fenceStart != null) {
      fencedRanges.add((start: fenceStart, end: text.length));
    }

    if (allowDetails) {
      bool inFence(int pos) {
        for (final range in fencedRanges) {
          if (pos < range.start) return false;
          if (pos < range.end) return true;
        }
        return false;
      }

      // 全文扫描 <details ...>...</details>，兼容含多行 style 属性的正则输出。
      final tokens = [
        for (final token in _detailTokens.allMatches(text))
          if (!inFence(token.start)) token,
      ];
      final nextCode = <int, int>{};
      final codeClosers = <int, int>{};
      for (var index = tokens.length - 1; index >= 0; index--) {
        final token = tokens[index];
        if (text.codeUnitAt(token.start) != 96 || _escaped(text, token.start)) {
          continue;
        }
        final length = token.end - token.start;
        final close = codeClosers[length];
        if (close != null &&
            !text.substring(token.end, tokens[close].start).contains('\n')) {
          nextCode[index] = close;
        }
        codeClosers[length] = index;
      }
      var detailDepth = 0;
      int? detailStart;
      int? bodyStart;
      for (var index = 0; index < tokens.length; index++) {
        final token = tokens[index];
        if (_escaped(text, token.start)) continue;
        final close = nextCode[index];
        if (close != null) {
          index = close;
          continue;
        }
        if (text.codeUnitAt(token.start) == 96) continue;
        if (!token.group(0)!.startsWith('</')) {
          if (detailDepth++ == 0) {
            detailStart = token.start;
            bodyStart = token.end;
          }
        } else if (detailDepth > 0 && --detailDepth == 0) {
          final openTag = text.substring(detailStart!, bodyStart!);
          final content = text.substring(bodyStart, token.start);
          final summary = _summaryPattern.firstMatch(content);
          final rawBody = content.substring(summary?.end ?? 0);
          final title = summary == null ? '' : _plainSummary(summary.group(1)!);
          final style = _DetailStyle.parse(
            openTag: openTag,
            summaryHtml: summary?.group(0),
            rawBody: rawBody,
          );
          details.add(
            _ReadingDetail(
              start: detailStart,
              end: token.end,
              summary: title,
              body: _cleanDetailBody(rawBody),
              style: style,
            ),
          );
          if (details.length > ChatMarkdownDocument.maxBlocks) return empty;
          detailStart = null;
          bodyStart = null;
        }
      }
    }
    return _ReadingLayout(
      details: List.unmodifiable(details),
      languages: List.unmodifiable(languages),
    );
  }

  static bool _escaped(String text, int offset) {
    var slashes = 0;
    while (offset > 0 && text.codeUnitAt(--offset) == 92) {
      slashes++;
    }
    return slashes.isOdd;
  }

  static final _unknownXmlTag = RegExp(
    r'</?(?!(?:details|summary|div|span|p|br|i|b|strong|em|u|s|del|ins|code|pre|blockquote|ul|ol|li|a|img|hr|table|thead|tbody|tr|th|td|h[1-6]|sub|sup|mark|q|small)\b)[A-Za-z][A-Za-z0-9_-]*\s*>',
    caseSensitive: false,
  );
  static final _standaloneJsonArray = RegExp(
    r'^[ \t]*(\[\s*\{[\s\S]*?\}\s*\])[ \t]*$',
    multiLine: true,
  );
  static final _trailingSummaryArrow = RegExp(r'\s*[❯▸▶▾▼›]+$');

  static String _cleanDetailBody(String body) {
    final chunks = _splitHtmlFences(body);
    final out = StringBuffer();
    for (final chunk in chunks) {
      if (chunk.fenced) {
        out.write(chunk.text);
        continue;
      }
      for (final part in _splitInlineCode(chunk.text)) {
        if (part.code) {
          out.write(part.text);
          continue;
        }
        var cleaned = _stripLayoutTags(part.text)
            .replaceAll(_unknownXmlTag, '\n');
        cleaned = cleaned.replaceAllMapped(
          _standaloneJsonArray,
          (match) => '\n```json\n${match.group(1)!.trim()}\n```\n',
        );
        out.write(cleaned);
      }
    }
    return out
        .toString()
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  static String _plainSummary(String text) => text
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceFirst(_trailingSummaryArrow, '')
      .trim();
}

class _ReadingFoldCard extends StatelessWidget {
  const _ReadingFoldCard({
    super.key,
    required this.title,
    required this.child,
    this.detailStyle,
  });

  final String title;
  final Widget child;
  final _DetailStyle? detailStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final custom = detailStyle;
    final radius = BorderRadius.circular(custom?.borderRadius ?? 12);
    final borderColor = custom?.borderColor ?? nyx.border;
    final borderWidth = custom?.borderWidth ?? 1.0;
    final titleColor = custom?.titleColor ?? nyx.text;
    final iconColor = custom?.titleColor ?? nyx.accent;
    final baseTitleStyle = theme.textTheme.bodyMedium;
    final titleStyle = baseTitleStyle?.copyWith(
      color: titleColor,
      fontWeight: custom?.titleBold == true ? FontWeight.w700 : null,
      letterSpacing: custom?.titleLetterSpacing,
      fontSize: custom?.fontSize ?? baseTitleStyle.fontSize,
      fontFamily: custom?.serif == true ? 'serif' : baseTitleStyle.fontFamily,
    );
    Widget body = child;
    if (custom?.maxBodyHeight != null) {
      body = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: custom!.maxBodyHeight!),
        child: SingleChildScrollView(primary: false, child: body),
      );
    }
    final tile = ExpansionTile(
      title: Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: titleStyle,
      ),
      dense: true,
      minTileHeight: custom != null ? 40 : 48,
      tilePadding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
      childrenPadding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 10),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      iconColor: iconColor,
      collapsedIconColor: iconColor,
      shape: const Border(),
      collapsedShape: const Border(),
      maintainState: false,
      expansionAnimationStyle: AnimationStyle(
        duration: NyxMotion.duration(context, NyxMotion.medium),
        reverseDuration: NyxMotion.duration(context, NyxMotion.short),
        curve: NyxMotion.curve,
        reverseCurve: NyxMotion.curve,
      ),
      children: [
        if (custom?.dividerColor != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Divider(
              height: 1,
              thickness: 1,
              color: custom!.dividerColor,
            ),
          ),
        body,
      ],
    );
    if (custom == null) {
      return Card(
        margin: EdgeInsets.zero,
        color: nyx.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: borderColor, width: borderWidth),
        ),
        clipBehavior: Clip.antiAlias,
        child: tile,
      );
    }
    return ClipRRect(
      borderRadius: radius,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: custom.gradientColors == null
              ? (custom.backgroundColor ?? nyx.surface)
              : null,
          gradient: custom.gradientColors != null
              ? LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: custom.gradientColors!,
                )
              : null,
          borderRadius: radius,
          border: Border.all(color: borderColor, width: borderWidth),
        ),
        child: Material(type: MaterialType.transparency, child: tile),
      ),
    );
  }
}

class _LoadStatusBarCard extends StatelessWidget {
  const _LoadStatusBarCard({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final radius = BorderRadius.circular(12);
    return Card(
      margin: EdgeInsets.zero,
      color: nyx.surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: nyx.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.layers_outlined, size: 18, color: nyx.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  NyxStrings.tr(context, '点击加载状态栏', 'Tap to load status bar'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: nyx.text,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(Icons.play_arrow_rounded, size: 18, color: nyx.accent),
            ],
          ),
        ),
      ),
    );
  }
}

/// 历史楼层按需加载状态栏时显示的轻量提示条，支持一键切回最新楼层状态栏。
class ChatHistoricalStatusBarBanner extends StatelessWidget {
  const ChatHistoricalStatusBarBanner({
    super.key,
    required this.onReturnToLatest,
  });

  final VoidCallback onReturnToLatest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: nyx.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Row(
          children: [
            Icon(Icons.history_rounded, size: 15, color: nyx.muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                NyxStrings.tr(context, '已加载该楼层状态栏', 'Viewing floor status bar'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
              ),
            ),
            TextButton(
              onPressed: onReturnToLatest,
              style: TextButton.styleFrom(
                foregroundColor: nyx.accent,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                NyxStrings.tr(context, '返回最新状态栏', 'Return to latest'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
