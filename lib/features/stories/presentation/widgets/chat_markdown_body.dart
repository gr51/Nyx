// 安全呈现聊天 Markdown、按需展开的阅读卡片与内嵌卡片路由，保留搜索原文与主题语义色。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_streaming_fade_text.dart';

import 'chat_markdown_ast.dart';
import 'chat_markdown_document.dart';
import 'chat_search_text.dart';
import 'chat_inline_html_block.dart';
import '../../data/services/chat_readable_preview.dart';
import '../services/chat_sandbox_document_source.dart'
    show RenderableFrontendCardScan, scanRenderableFrontendCard;
import 'chat_compatibility_surface.dart';
import 'chat_inline_card_scope.dart';

part 'chat_markdown_body_parts.dart';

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
  List<ChatInlineHtmlSegment>? _inlineHtmlSegments;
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
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
      _inlineHtmlSegments = null;
      _layout = null;
      if (widget.isStreaming && !searching && match == null) {
        final streamingText = ChatMarkdownDocument.stripHtmlComments(
          effectiveText,
        ).trimLeft();
        return NyxStreamingFadeText(streamingText, style: widget.style);
      }
      final cleanedText = ChatMarkdownDocument.stripHtmlComments(effectiveText);
      return ChatSearchText(cleanedText, style: widget.style);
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
      _inlineHtmlSegments = embeddedSegments.isEmpty
          ? scanInlineStyledHtmlSegments(effectiveText)
          : null;
      _displayText = _inlineHtmlSegments != null
          ? effectiveText
          : embeddedSegments.isEmpty
          ? _readableEmbeddedHtml(effectiveText)
          : _readableEmbeddedHtmlOutsideSegments(
              effectiveText,
              embeddedSegments,
            );
      _layout = null;
    }
    final inlineHtmlSegments = _inlineHtmlSegments;
    final displayText = _displayText ?? effectiveText;
    final threshold = widget.collapseThreshold;
    if (threshold != null && displayText.length > threshold) {
      return _ReadingFoldCard(
        key: ValueKey(widget.text),
        title: NyxStrings.tr(context, '长消息', 'Long message'),
        child: _section(displayText),
      );
    }
    if (inlineHtmlSegments != null) {
      final children = <Widget>[
        for (final segment in inlineHtmlSegments)
          switch (segment) {
            ChatInlineHtmlMarkdownSegment(:final text) => _section(text),
            ChatInlineHtmlNodeSegment(:final node) => ChatInlineHtmlBlockView(
              node: node,
              baseStyle: widget.style,
            ),
          },
      ];
      if (children.isNotEmpty) return _column(children, nyx);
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
      crossAxisAlignment: CrossAxisAlignment.stretch,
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

