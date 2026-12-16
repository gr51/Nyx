// 安全呈现聊天 Markdown、按需展开的阅读卡片与内嵌卡片路由，保留搜索原文与主题语义色。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_streaming_fade_text.dart';

import 'chat_markdown_ast.dart';
import 'chat_markdown_document.dart';
import 'chat_search_text.dart';
import '../../data/services/chat_readable_preview.dart';
import '../services/chat_sandbox_document_source.dart'
    show RenderableFrontendCardScan, scanRenderableFrontendCard;
import 'chat_compatibility_surface.dart';
import 'chat_inline_card_scope.dart';

class ChatMarkdownBody extends StatefulWidget {
  const ChatMarkdownBody(
    this.text, {
    super.key,
    this.style,
    this.isStreaming = false,
    this.useSemanticTones = true,
    this.collapseThreshold = 6000,
    this.collapseHtmlCard = false,
    this.compatibilityMessageKey,
  }) : assert(collapseThreshold == null || collapseThreshold > 0),
       _detailsDepth = 0;

  const ChatMarkdownBody._section(
    this.text, {
    required this.style,
    required this.useSemanticTones,
    required this._detailsDepth,
  }) : isStreaming = false,
       collapseThreshold = null,
       collapseHtmlCard = false,
       compatibilityMessageKey = null;

  final String text;
  final TextStyle? style;
  final bool isStreaming;
  final bool useSemanticTones;
  final bool collapseHtmlCard;
  final String? compatibilityMessageKey;

  /// 按 UTF-16 代码单元计数；设为 null 时仅折叠显式 details 块。
  final int? collapseThreshold;
  final int _detailsDepth;
  @override
  State<ChatMarkdownBody> createState() => _ChatMarkdownBodyState();
}

class _ChatMarkdownBodyState extends State<ChatMarkdownBody> {
  String? _source;
  Object? _segmentFingerprint;
  String? _displayText;
  _ReadingLayout? _layout;
  String? _inlineTextSource;
  String? _inlineTextCached;
  String? _previewSource;
  ({String text, bool hasCard})? _previewCached;
  String? _renderableScanSource;
  RenderableFrontendCardScan? _renderableScanCached;

  String _readableInlineText() {
    if (identical(_inlineTextSource, widget.text) &&
        _inlineTextCached != null) {
      return _inlineTextCached!;
    }
    final readable = readableInlineCardText(widget.text);
    _inlineTextSource = widget.text;
    _inlineTextCached = readable;
    return readable;
  }

  RenderableFrontendCardScan _renderableCardScan() {
    if (identical(_renderableScanSource, widget.text) &&
        _renderableScanCached != null) {
      return _renderableScanCached!;
    }
    final scanned = scanRenderableFrontendCard(widget.text);
    _renderableScanSource = widget.text;
    _renderableScanCached = scanned;
    return scanned;
  }

  @override
  void didUpdateWidget(ChatMarkdownBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget._detailsDepth != widget._detailsDepth) _layout = null;
  }

  @override
  Widget build(BuildContext context) {
    final searching =
        context.dependOnInheritedWidgetOfExactType<ChatSearchModeScope>() !=
        null;
    final match = context
        .dependOnInheritedWidgetOfExactType<ChatSearchScope>()
        ?.match;
    final nyx = context.nyx;
    var effectiveText = widget.text;
    if (!searching && !widget.isStreaming && widget.collapseHtmlCard) {
      final messageKey = widget.compatibilityMessageKey;
      final scope = messageKey == null
          ? null
          : ChatInlineCompatibilityScope.maybeOf(context);
      final inlineCard = messageKey == null ? null : scope?.cardFor(messageKey);
      if (inlineCard != null) {
        final readable = _readableInlineText();
        final showHistoricalBanner =
            messageKey != null && scope?.isHistoricalMessageFor(messageKey) == true;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (readable.isNotEmpty)
              match != null
                  ? ChatSearchText(readable, style: widget.style)
                  : ChatMarkdownBody._section(
                      readable,
                      style: widget.style,
                      useSemanticTones: widget.useSemanticTones,
                      detailsDepth: 0,
                    ),
            if (showHistoricalBanner)
              Padding(
                padding: EdgeInsets.only(
                  top: readable.isNotEmpty ? 8 : 0,
                  bottom: 6,
                ),
                child: ChatHistoricalStatusBarBanner(
                  onReturnToLatest: scope!.onReturnToLatest!,
                ),
              ),
            inlineCard,
          ],
        );
      }
      final canLoadOnDemand =
          messageKey != null && scope?.canLoadMessageFor(messageKey) == true;
      if (canLoadOnDemand && widget.text.contains('<')) {
        final scan = _renderableCardScan();
        if (scan.hasDocument) {
          final readable = _readableInlineText();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (readable.isNotEmpty) ...[
                match != null
                    ? ChatSearchText(readable, style: widget.style)
                    : ChatMarkdownBody._section(
                        readable,
                        style: widget.style,
                        useSemanticTones: widget.useSemanticTones,
                        detailsDepth: 0,
                      ),
                const SizedBox(height: 8),
              ],
              _LoadStatusBarCard(
                key: ValueKey(('load-status-bar', messageKey)),
                onTap: () => scope!.loadMessage(messageKey),
              ),
            ],
          );
        }
        if (scan.interactiveSegments.isNotEmpty) {
          final children = <Widget>[];
          var cursor = 0;
          for (final (index, segment) in scan.interactiveSegments.indexed) {
            final start = segment.start.clamp(cursor, widget.text.length);
            final end = segment.end.clamp(start, widget.text.length);
            if (start > cursor) {
              final textPart = widget.text.substring(cursor, start).trim();
              if (textPart.isNotEmpty) {
                children.add(
                  match != null
                      ? ChatSearchText(textPart, style: widget.style)
                      : ChatMarkdownBody._section(
                          textPart,
                          style: widget.style,
                          useSemanticTones: widget.useSemanticTones,
                          detailsDepth: 0,
                        ),
                );
              }
            }
            children.add(
              _LoadStatusBarCard(
                key: ValueKey(('load-status-bar', messageKey, index)),
                onTap: () => scope!.loadMessage(messageKey),
              ),
            );
            cursor = end;
          }
          if (cursor < widget.text.length) {
            final tail = widget.text.substring(cursor).trim();
            if (tail.isNotEmpty) {
              children.add(
                match != null
                    ? ChatSearchText(tail, style: widget.style)
                    : ChatMarkdownBody._section(
                        tail,
                        style: widget.style,
                        useSemanticTones: widget.useSemanticTones,
                        detailsDepth: 0,
                      ),
              );
            }
          }
          if (children.isNotEmpty) return _column(children, nyx);
        }
      }
      final ({String text, bool hasCard}) preview;
      if (identical(_previewSource, widget.text) && _previewCached != null) {
        preview = _previewCached!;
      } else {
        preview = readableCharacterCardPreview(widget.text);
        _previewSource = widget.text;
        _previewCached = preview;
      }
      if (preview.hasCard) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (preview.text.isNotEmpty)
              match != null
                  ? ChatSearchText(preview.text, style: widget.style)
                  : ChatMarkdownBody._section(
                      preview.text,
                      style: widget.style,
                      useSemanticTones: widget.useSemanticTones,
                      detailsDepth: 0,
                    ),
            _ReadingFoldCard(
              key: ValueKey(('card-source', widget.text)),
              title: NyxStrings.tr(context, '查看卡片源码', 'View card source'),
              child: _section(widget.text),
            ),
          ],
        );
      }
      effectiveText = preview.text;
    }
    if (searching ||
        match != null ||
        widget.isStreaming ||
        nyx.layoutMode == NyxLayoutMode.galgame) {
      _source = null;
      _displayText = null;
      _layout = null;
      if (widget.isStreaming && !searching && match == null) {
        final streamingText = ChatMarkdownDocument.stripHtmlComments(
          effectiveText,
        ).trimLeft();
        return NyxStreamingFadeText(streamingText, style: widget.style);
      }
      return ChatSearchText(effectiveText, style: widget.style);
    }
    final embeddedSegments = widget.compatibilityMessageKey == null
        ? const <({int start, int end, int frameIndex, Widget card})>[]
        : ChatInlineCompatibilityScope.maybeOf(context)
                  ?.segmentsFor(widget.compatibilityMessageKey!) ??
              const <({int start, int end, int frameIndex, Widget card})>[];
    final segmentFingerprint = Object.hashAll([
      for (final segment in embeddedSegments)
        (segment.start, segment.end, segment.frameIndex),
    ]);
    if (_source != effectiveText || _segmentFingerprint != segmentFingerprint) {
      _source = effectiveText;
      _segmentFingerprint = segmentFingerprint;
      _displayText = embeddedSegments.isEmpty
          ? _readableEmbeddedHtml(effectiveText)
          : _readableEmbeddedHtmlOutsideSegments(
              effectiveText,
              embeddedSegments,
            );
      _layout = null;
    }
    final displayText = _displayText ?? effectiveText;
    final threshold = widget.collapseThreshold;
    if (threshold != null && displayText.length > threshold) {
      return _ReadingFoldCard(
        key: ValueKey(widget.text),
        title: NyxStrings.tr(context, '长消息', 'Long message'),
        child: _section(displayText),
      );
    }
    final layout = _layout ??= _ReadingLayout.scan(
      displayText,
      allowDetails: widget._detailsDepth < ChatMarkdownDocument.maxInlineDepth,
    );
    if (layout.details.isNotEmpty) {
      final children = <Widget>[];
      var cursor = 0;
      for (final detail in layout.details) {
        final before = displayText.substring(cursor, detail.start);
        if (before.trim().isNotEmpty) children.add(_section(before));
        children.add(
          _ReadingFoldCard(
            key: ValueKey((widget.text, detail.start)),
            title: detail.summary.isEmpty
                ? NyxStrings.tr(context, '展开内容', 'Show details')
                : detail.summary,
            detailStyle: detail.style,
            child: _section(
              detail.body,
              nested: true,
              styleOverride: detail.style?.bodyTextStyle(
                widget.style ?? DefaultTextStyle.of(context).style,
              ),
            ),
          ),
        );
        cursor = detail.end;
      }
      final after = displayText.substring(cursor);
      if (after.trim().isNotEmpty) children.add(_section(after));
      return _column(children, nyx);
    }
    return ChatMarkdownAstView(
      text: displayText,
      style: widget.style,
      useSemanticTones: widget.useSemanticTones,
    );
  }

  Widget _section(
    String text, {
    bool nested = false,
    TextStyle? styleOverride,
  }) => ChatMarkdownBody._section(
    text,
    style: styleOverride ?? widget.style,
    useSemanticTones: widget.useSemanticTones,
    detailsDepth: widget._detailsDepth + (nested ? 1 : 0),
  );

  Widget _column(List<Widget> children, NyxTheme nyx) {
    if (children.length == 1) return children.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < children.length; index++) ...[
          if (index > 0)
            SizedBox(height: nyx.layoutMode == NyxLayoutMode.novel ? 11 : 8),
          children[index],
        ],
      ],
    );
  }
}

final _embeddedHtmlStyle = RegExp(
  r'<style\b[^>]*>[\s\S]*?</style\s*>',
  caseSensitive: false,
);
final _embeddedHtmlLayoutTag = RegExp(
  r'</?(div|span|p|br|i|b)\b[^<>]*>',
  caseSensitive: false,
);
final _embeddedMarkdownFence = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');

String _readableEmbeddedHtmlOutsideSegments(
  String source,
  List<({int start, int end, int frameIndex, Widget card})> segments,
) {
  final ordered = [...segments]..sort((a, b) => a.start - b.start);
  final output = StringBuffer();
  var cursor = 0;
  for (final segment in ordered) {
    final start = segment.start.clamp(cursor, source.length);
    final end = segment.end.clamp(start, source.length);
    output.write(_readableEmbeddedHtml(source.substring(cursor, start)));
    output.write(source.substring(start, end));
    cursor = end;
  }
  output.write(_readableEmbeddedHtml(source.substring(cursor)));
  return output.toString();
}

String _readableEmbeddedHtml(String source) {
  if (source.length > ChatMarkdownDocument.maxCodeUnits ||
      source.split('\n').length > ChatMarkdownDocument.maxLines) {
    return source;
  }
  final chunks = _splitHtmlFences(source);
  final processed = <_HtmlSourceChunk>[];
  var foundStyle = false;
  for (final chunk in chunks) {
    if (chunk.fenced) {
      processed.add(chunk);
      continue;
    }
    for (final indentedChunk in _splitIndentedCode(chunk.text)) {
      if (indentedChunk.code) {
        processed.add(indentedChunk);
        continue;
      }
      for (final codeChunk in _splitInlineCode(indentedChunk.text)) {
        if (codeChunk.code) {
          processed.add(codeChunk);
          continue;
        }
        final text = codeChunk.text.replaceAllMapped(_embeddedHtmlStyle, (_) {
          foundStyle = true;
          return ' ';
        });
        processed.add(_HtmlSourceChunk(text, code: false));
      }
    }
  }
  final hasPairedLayout = !foundStyle && processed.any(
    (chunk) => !chunk.fenced && !chunk.code && _hasPairedLayoutTag(chunk.text),
  );
  if (!foundStyle && !hasPairedLayout) return source;

  final hasLayout = foundStyle || hasPairedLayout;
  final output = processed.map((chunk) {
    if (chunk.fenced || chunk.code) return chunk.text;
    return hasLayout ? _toReadableHtmlText(chunk.text) : chunk.text;
  }).join();
  return output.trim();
}

List<_HtmlSourceChunk> _splitHtmlFences(String source) {
  final chunks = <_HtmlSourceChunk>[];
  final lines = source.split('\n');
  var plain = StringBuffer();
  StringBuffer? fenced;
  String? marker;
  void flushPlain() {
    if (plain.isEmpty) return;
    chunks.add(_HtmlSourceChunk(plain.toString()));
    plain = StringBuffer();
  }

  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    final newline = index + 1 < lines.length ? '\n' : '';
    final match = _embeddedMarkdownFence.firstMatch(line);
    final token = match?.group(1);
    final info = match?.group(2) ?? '';
    if (marker == null) {
      final opens =
          token != null && (!token.startsWith('`') || !info.contains('`'));
      if (opens) {
        flushPlain();
        marker = token;
        fenced = StringBuffer()
          ..write(line)
          ..write(newline);
      } else {
        plain
          ..write(line)
          ..write(newline);
      }
      continue;
    }

    fenced!
      ..write(line)
      ..write(newline);
    final closes =
        token != null &&
        token.startsWith(marker[0]) &&
        token.length >= marker.length &&
        info.trim().isEmpty;
    if (closes) {
      chunks.add(_HtmlSourceChunk(fenced.toString(), fenced: true));
      fenced = null;
      marker = null;
    }
  }
  if (fenced case final remaining?) {
    chunks.add(_HtmlSourceChunk(remaining.toString(), fenced: true));
  }
  flushPlain();
  return chunks;
}

bool _hasPairedLayoutTag(String source) {
  final tags = <String, ({bool opening, bool closing})>{};
  for (final match in _embeddedHtmlLayoutTag.allMatches(source)) {
    final raw = match.group(0)!;
    final name = match.group(1)!.toLowerCase();
    final closing = raw.startsWith('</');
    if (name == 'br' || raw.trimRight().endsWith('/>')) continue;
    final current = tags[name] ?? (opening: false, closing: false);
    tags[name] = closing
        ? (opening: current.opening, closing: true)
        : (opening: true, closing: current.closing);
  }
  return tags.values.any((tag) => tag.opening && tag.closing);
}

List<_HtmlSourceChunk> _splitIndentedCode(String source) {
  final chunks = <_HtmlSourceChunk>[];
  final lines = source.split('\n');
  var plain = StringBuffer();
  var code = StringBuffer();
  void flushPlain() {
    if (plain.isEmpty) return;
    chunks.add(_HtmlSourceChunk(plain.toString()));
    plain = StringBuffer();
  }

  void flushCode() {
    if (code.isEmpty) return;
    chunks.add(_HtmlSourceChunk(code.toString(), code: true));
    code = StringBuffer();
  }

  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    final newline = index + 1 < lines.length ? '\n' : '';
    if (RegExp(r'^(?: {4,}|\t)').hasMatch(line)) {
      flushPlain();
      code
        ..write(line)
        ..write(newline);
    } else {
      flushCode();
      plain
        ..write(line)
        ..write(newline);
    }
  }
  flushCode();
  flushPlain();
  return chunks.isEmpty ? [_HtmlSourceChunk(source)] : chunks;
}

List<_HtmlSourceChunk> _splitInlineCode(String source) {
  final chunks = <_HtmlSourceChunk>[];
  var plainStart = 0;
  var index = 0;
  while (index < source.length) {
    if (source.codeUnitAt(index) != 96 || _isEscapedBacktick(source, index)) {
      index++;
      continue;
    }
    var markerEnd = index + 1;
    while (markerEnd < source.length && source.codeUnitAt(markerEnd) == 96) {
      markerEnd++;
    }
    final marker = source.substring(index, markerEnd);
    final close = _matchingBacktick(source, marker, markerEnd);
    if (close == null) {
      index = markerEnd;
      continue;
    }
    if (plainStart < index) {
      chunks.add(_HtmlSourceChunk(source.substring(plainStart, index)));
    }
    final end = close + marker.length;
    chunks.add(_HtmlSourceChunk(source.substring(index, end), code: true));
    index = end;
    plainStart = end;
  }
  if (plainStart < source.length) {
    chunks.add(_HtmlSourceChunk(source.substring(plainStart)));
  }
  if (chunks.isEmpty) chunks.add(_HtmlSourceChunk(source));
  return chunks;
}

int? _matchingBacktick(String source, String marker, int start) {
  var candidate = source.indexOf(marker, start);
  while (candidate >= 0) {
    final beforeIsTick =
        candidate > 0 && source.codeUnitAt(candidate - 1) == 96;
    final end = candidate + marker.length;
    final afterIsTick = end < source.length && source.codeUnitAt(end) == 96;
    if (!beforeIsTick &&
        !afterIsTick &&
        !_isEscapedBacktick(source, candidate)) {
      return candidate;
    }
    candidate = source.indexOf(marker, candidate + 1);
  }
  return null;
}

bool _isEscapedBacktick(String source, int index) {
  var slashes = 0;
  while (index > 0 && source.codeUnitAt(--index) == 92) {
    slashes++;
  }
  return slashes.isOdd;
}

final _detailsBlockPreserve = RegExp(
  r'<details(?:\s[^<>]*)?>[\s\S]*?</details\s*>',
  caseSensitive: false,
);

String _stripLayoutTags(String source) => source
    .replaceAllMapped(_embeddedHtmlLayoutTag, (match) {
      final tag = match.group(1)!.toLowerCase();
      if (tag == 'br' || tag == 'div' || tag == 'p') return '\n';
      return '';
    })
    .replaceAll(RegExp(r'[ \t]+\n'), '\n')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n');

String _toReadableHtmlText(String source) {
  if (!_detailsBlockPreserve.hasMatch(source)) {
    return _stripLayoutTags(source).trim();
  }
  final out = StringBuffer();
  var cursor = 0;
  for (final match in _detailsBlockPreserve.allMatches(source)) {
    if (match.start > cursor) {
      out.write(_stripLayoutTags(source.substring(cursor, match.start)));
    }
    out.write(match.group(0));
    cursor = match.end;
  }
  if (cursor < source.length) {
    out.write(_stripLayoutTags(source.substring(cursor)));
  }
  return out.toString().replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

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
