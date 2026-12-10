// 安全呈现聊天 Markdown、代码复制与按需展开的阅读卡片，保留搜索原文与主题语义色。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import 'chat_markdown_document.dart';
import 'chat_search_text.dart';
import '../../data/services/chat_readable_preview.dart';
import 'chat_compatibility_surface.dart';

/// 匹配角色扮演正文中的中英文引号对白，不跨越换行，避免失配污染整段。
final _dialogueQuotePattern = RegExp(
  r'「[^「」\n]+」|『[^『』\n]+』|“[^“”\n]+”|"[^"\n]+"',
);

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
  String? _displayText;
  ChatMarkdownDocument? _document;
  _ReadingLayout? _layout;
  bool _parsed = false;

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
    if (!searching &&
        match == null &&
        !widget.isStreaming &&
        widget.collapseHtmlCard) {
      final messageKey = widget.compatibilityMessageKey;
      final inlineCard = messageKey == null
          ? null
          : ChatInlineCompatibilityScope.maybeOf(context)?.cardFor(messageKey);
      if (inlineCard != null) {
        final readable = readableInlineCardText(widget.text);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (readable.isNotEmpty)
              ChatMarkdownBody._section(
                readable,
                style: widget.style,
                useSemanticTones: widget.useSemanticTones,
                detailsDepth: 0,
              ),
            inlineCard,
          ],
        );
      }
      final readable = readableCharacterCardText(widget.text);
      if (readable != widget.text) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ChatMarkdownBody._section(
              readable,
              style: widget.style,
              useSemanticTones: widget.useSemanticTones,
              detailsDepth: 0,
            ),
            _ReadingFoldCard(
              key: ValueKey(('card-source', widget.text)),
              title: '查看卡片源码',
              child: _section(widget.text),
            ),
          ],
        );
      }
    }
    if (searching ||
        match != null ||
        widget.isStreaming ||
        nyx.layoutMode == NyxLayoutMode.galgame) {
      _source = null;
      _displayText = null;
      _document = null;
      _layout = null;
      _parsed = false;
      return ChatSearchText(widget.text, style: widget.style);
    }
    if (!identical(_source, widget.text)) {
      _source = widget.text;
      _displayText = _readableEmbeddedHtml(widget.text);
      _document = null;
      _layout = null;
      _parsed = false;
    }
    final displayText = _displayText ?? widget.text;
    if (MediaQuery.maybeOf(context)?.accessibleNavigation == true) {
      return ChatSearchText(displayText, style: widget.style);
    }
    final threshold = widget.collapseThreshold;
    if (threshold != null && displayText.length > threshold) {
      return _ReadingFoldCard(
        key: ValueKey(widget.text),
        title: '长消息',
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
            title: detail.summary,
            child: _section(detail.body, nested: true),
          ),
        );
        cursor = detail.end;
      }
      final after = displayText.substring(cursor);
      if (after.trim().isNotEmpty) children.add(_section(after));
      return _column(children, nyx);
    }
    if (!_parsed) {
      _document = ChatMarkdownDocument.parse(displayText);
      _parsed = true;
    }
    final document = _document;
    if (document == null || document.blocks.isEmpty) {
      return Text(displayText, style: widget.style);
    }
    if (document.blocks.length == 1) {
      final block = document.blocks.single;
      if (block.kind == ChatMarkdownBlockKind.paragraph &&
          block.runs.every((run) => !run.bold && !run.italic && !run.code) &&
          (!widget.useSemanticTones ||
              !_dialogueQuotePattern.hasMatch(displayText))) {
        return Text(displayText, style: widget.style);
      }
    }
    var codeIndex = 0;
    return _column([
      for (final block in document.blocks)
        if (block.kind == ChatMarkdownBlockKind.code)
          _codeBlock(
            context,
            block.text,
            nyx,
            language: codeIndex < layout.languages.length
                ? layout.languages[codeIndex++]
                : '代码',
          )
        else
          _block(context, block, nyx),
    ], nyx);
  }

  Widget _section(String text, {bool nested = false}) =>
      ChatMarkdownBody._section(
        text,
        style: widget.style,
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

  Widget _block(BuildContext context, ChatMarkdownBlock block, NyxTheme nyx) =>
      switch (block.kind) {
        ChatMarkdownBlockKind.paragraph => Text.rich(
          _span(block.runs, nyx, semanticTones: widget.useSemanticTones),
          style: widget.style,
        ),
        ChatMarkdownBlockKind.quote => Container(
          padding: const EdgeInsetsDirectional.only(start: 12),
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(
                color: widget.useSemanticTones
                    ? nyx.accent
                    : (widget.style?.color ?? nyx.accent).withValues(
                        alpha: 0.65,
                      ),
                width: 2.5,
              ),
            ),
          ),
          child: Text.rich(
            _span(block.runs, nyx, semanticTones: widget.useSemanticTones),
            // 用户气泡与自定义正文保留自己的前景色，不能套用浅色表面的次级色。
            style: widget.useSemanticTones
                ? (widget.style ?? DefaultTextStyle.of(context).style)
                      .copyWith(color: nyx.muted)
                : widget.style,
          ),
        ),
        ChatMarkdownBlockKind.listItem => Padding(
          padding: const EdgeInsetsDirectional.only(start: 8),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '${block.marker} '),
                _span(block.runs, nyx, semanticTones: widget.useSemanticTones),
              ],
            ),
            style: widget.style,
          ),
        ),
        ChatMarkdownBlockKind.code => _codeBlock(
          context,
          block.text,
          nyx,
          language: '代码',
        ),
      };

  static TextSpan _span(
    List<ChatMarkdownRun> runs,
    NyxTheme nyx, {
    required bool semanticTones,
  }) {
    final children = <InlineSpan>[];
    for (final run in runs) {
      if (run.code) {
        children.add(
          TextSpan(
            text: run.text,
            style: TextStyle(
              fontFamily: 'monospace',
              backgroundColor: nyx.border.withValues(alpha: 0.38),
              fontWeight: run.bold ? FontWeight.w700 : null,
              fontStyle: run.italic ? FontStyle.italic : null,
            ),
          ),
        );
        continue;
      }
      if (run.italic && !run.bold && semanticTones) {
        children.add(
          TextSpan(
            text: run.text,
            style: TextStyle(fontStyle: FontStyle.italic, color: nyx.emColor),
          ),
        );
        continue;
      }
      if (semanticTones &&
          !run.italic &&
          _dialogueQuotePattern.hasMatch(run.text)) {
        var cursor = 0;
        for (final match in _dialogueQuotePattern.allMatches(run.text)) {
          if (match.start > cursor) {
            children.add(
              TextSpan(
                text: run.text.substring(cursor, match.start),
                style: run.bold
                    ? const TextStyle(fontWeight: FontWeight.w700)
                    : null,
              ),
            );
          }
          children.add(
            TextSpan(
              text: match.group(0),
              style: TextStyle(
                color: nyx.quoteColor,
                fontWeight: run.bold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          );
          cursor = match.end;
        }
        if (cursor < run.text.length) {
          children.add(
            TextSpan(
              text: run.text.substring(cursor),
              style: run.bold
                  ? const TextStyle(fontWeight: FontWeight.w700)
                  : null,
            ),
          );
        }
        continue;
      }
      children.add(
        TextSpan(
          text: run.text,
          style: TextStyle(
            fontWeight: run.bold ? FontWeight.w700 : null,
            fontStyle: run.italic ? FontStyle.italic : null,
          ),
        ),
      );
    }
    return TextSpan(children: children);
  }

  Widget _codeBlock(
    BuildContext context,
    String code,
    NyxTheme nyx, {
    String language = '代码',
  }) => Container(
    width: double.infinity,
    padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 8),
    decoration: BoxDecoration(
      color: nyx.surface,
      border: Border.all(color: nyx.border),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Container(
              constraints: const BoxConstraints(maxWidth: 144),
              padding: const EdgeInsetsDirectional.symmetric(
                horizontal: 7,
                vertical: 3,
              ),
              decoration: BoxDecoration(
                color: nyx.border.withValues(alpha: 0.38),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                language,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: nyx.muted,
                  fontFamily: 'monospace',
                ),
              ),
            ),
            Tooltip(
              message: '复制代码',
              child: TextButton.icon(
                onPressed: () async {
                  var label = '代码已复制';
                  try {
                    await Clipboard.setData(ClipboardData(text: code));
                  } on PlatformException {
                    label = '无法复制代码，请重试';
                  } on MissingPluginException {
                    label = '无法复制代码，请重试';
                  }
                  if (!context.mounted) return;
                  showNyxNotice(
                    context,
                    label,
                    isError: label.startsWith('无法'),
                  );
                },
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('复制代码'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 40),
                  padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
                  visualDensity: VisualDensity.compact,
                  textStyle: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          primary: false,
          padding: const EdgeInsetsDirectional.only(end: 8),
          child: SelectionArea(
            child: Text(
              code,
              softWrap: false,
              style: (widget.style ?? DefaultTextStyle.of(context).style)
                  .copyWith(color: nyx.text, fontFamily: 'monospace'),
            ),
          ),
        ),
      ],
    ),
  );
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
    for (final codeChunk in _splitInlineCode(chunk.text)) {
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
  if (!foundStyle) return source;

  final hasLayout = processed.any(
    (chunk) =>
        !chunk.fenced &&
        !chunk.code &&
        _embeddedHtmlLayoutTag.hasMatch(chunk.text),
  );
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

String _toReadableHtmlText(String source) => source
    .replaceAllMapped(_embeddedHtmlLayoutTag, (match) {
      final tag = match.group(1)!.toLowerCase();
      if (tag == 'br' || tag == 'div' || tag == 'p') return '\n';
      return '';
    })
    .replaceAll(RegExp(r'[ \t]+\n'), '\n')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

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
  });

  final int start;
  final int end;
  final String summary;
  final String body;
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
    String? fence;
    var detailDepth = 0;
    int? detailStart;
    int? bodyStart;
    var offset = 0;
    for (final sourceLine in lines) {
      final line = sourceLine.endsWith('\r')
          ? sourceLine.substring(0, sourceLine.length - 1)
          : sourceLine;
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
          fence = null;
        }
      } else if (validFence) {
        fence = marker;
        languages.add(info.isEmpty ? '代码' : info.split(RegExp(r'\s+')).first);
      } else if (allowDetails) {
        final tokens = _detailTokens.allMatches(line).toList(growable: false);
        final nextCode = <int, int>{};
        final codeClosers = <int, int>{};
        for (var index = tokens.length - 1; index >= 0; index--) {
          final token = tokens[index];
          if (line.codeUnitAt(token.start) != 96 ||
              _escaped(line, token.start)) {
            continue;
          }
          final length = token.end - token.start;
          final close = codeClosers[length];
          if (close != null) nextCode[index] = close;
          codeClosers[length] = index;
        }
        for (var index = 0; index < tokens.length; index++) {
          final token = tokens[index];
          if (_escaped(line, token.start)) continue;
          final close = nextCode[index];
          if (close != null) {
            index = close;
            continue;
          }
          if (line.codeUnitAt(token.start) == 96) continue;
          if (!token.group(0)!.startsWith('</')) {
            if (detailDepth++ == 0) {
              detailStart = offset + token.start;
              bodyStart = offset + token.end;
            }
          } else if (detailDepth > 0 && --detailDepth == 0) {
            final content = text.substring(bodyStart!, offset + token.start);
            final summary = _summaryPattern.firstMatch(content);
            final title = summary == null
                ? ''
                : _plainSummary(summary.group(1)!);
            details.add(
              _ReadingDetail(
                start: detailStart!,
                end: offset + token.end,
                summary: title.isEmpty ? '展开内容' : title,
                body: content.substring(summary?.end ?? 0),
              ),
            );
            if (details.length > ChatMarkdownDocument.maxBlocks) return empty;
            detailStart = null;
            bodyStart = null;
          }
        }
      }
      offset += sourceLine.length + 1;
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

  static String _plainSummary(String text) => text
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

class _ReadingFoldCard extends StatelessWidget {
  const _ReadingFoldCard({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Card(
      margin: EdgeInsets.zero,
      color: nyx.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: nyx.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        title: Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(color: nyx.text),
        ),
        dense: true,
        minTileHeight: 48,
        tilePadding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
        childrenPadding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 10),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        iconColor: nyx.accent,
        collapsedIconColor: nyx.accent,
        shape: const Border(),
        collapsedShape: const Border(),
        maintainState: false,
        expansionAnimationStyle: AnimationStyle(
          duration: NyxMotion.duration(context, NyxMotion.medium),
          reverseDuration: NyxMotion.duration(context, NyxMotion.short),
          curve: NyxMotion.curve,
          reverseCurve: NyxMotion.curve,
        ),
        children: [child],
      ),
    );
  }
}
