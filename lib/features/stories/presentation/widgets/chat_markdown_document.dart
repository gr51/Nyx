// 有界解析聊天 Markdown 子集，保留代码原文并在超出预算时回退全文。
enum ChatMarkdownBlockKind { paragraph, quote, listItem, code }

class ChatMarkdownRun {
  const ChatMarkdownRun(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.code = false,
  });
  final String text;
  final bool bold;
  final bool italic;
  final bool code;
}

class ChatMarkdownBlock {
  const ChatMarkdownBlock(this.kind, this.text, this.runs, {this.marker});
  final ChatMarkdownBlockKind kind;
  final String text;
  final List<ChatMarkdownRun> runs;
  final String? marker;
}

class ChatMarkdownDocument {
  const ChatMarkdownDocument(this.blocks);
  static const maxCodeUnits = 65536;
  static const maxLines = 2048;
  static const maxBlocks = 256;
  static const maxInlineTokens = 4096;
  static const maxInlineDepth = 8;
  final List<ChatMarkdownBlock> blocks;
  static final _emptyPlaceholderTag = RegExp(
    r'<[A-Za-z][A-Za-z0-9_:-]{0,80}(?:\s+[^>]{0,160})?\s*/>',
  );
  static final _knownEmptyTag = RegExp(
    r'^<(?:br|hr|img|input|meta|link|source|track|wbr|area|base|col|embed|param)(?:\s|/>)',
    caseSensitive: false,
  );

  static String stripHtmlComments(String text) =>
      text.contains('<!--') || text.contains('/>')
          ? _stripHtmlCommentsOutsideFences(text)
          : text;

  static ChatMarkdownDocument? parse(String text) {
    if (text.length > maxCodeUnits) return null;
    final sanitized = stripHtmlComments(text);
    final lines = sanitized.split('\n');
    if (lines.length > maxLines) return null;
    final blocks = <ChatMarkdownBlock>[];
    final paragraph = <String>[];
    final inline = _InlineParser();
    var paragraphKind = ChatMarkdownBlockKind.paragraph;
    void flush() {
      if (paragraph.isEmpty) return;
      final content = paragraph.join('\n');
      blocks.add(
        ChatMarkdownBlock(paragraphKind, content, inline.parse(content)),
      );
      paragraph.clear();
    }

    var offset = 0;
    for (var index = 0; index < lines.length;) {
      if (blocks.length >= maxBlocks || inline.limited) return null;
      final line = lines[index];
      final trimmed = line.endsWith('\r')
          ? line.substring(0, line.length - 1)
          : line;
      final fence = _fence(trimmed);
      if (fence != null) {
        flush();
        offset += line.length + (index + 1 < lines.length ? 1 : 0);
        index++;
        final start = offset;
        while (index < lines.length && !_closes(lines[index], fence)) {
          offset += lines[index].length + (index + 1 < lines.length ? 1 : 0);
          index++;
        }
        final code = sanitized.substring(start, offset);
        if (index < lines.length) {
          offset += lines[index].length + (index + 1 < lines.length ? 1 : 0);
          index++;
        }
        blocks.add(
          ChatMarkdownBlock(ChatMarkdownBlockKind.code, code, const []),
        );
        continue;
      }
      final prefix = _prefix(trimmed);
      final quote = prefix < trimmed.length && trimmed.codeUnitAt(prefix) == 62;
      final item = _listItem(trimmed, prefix);
      if (trimmed.trim().isEmpty) {
        flush();
      } else if (item != null) {
        flush();
        blocks.add(
          ChatMarkdownBlock(
            ChatMarkdownBlockKind.listItem,
            item.text,
            inline.parse(item.text),
            marker: item.marker,
          ),
        );
      } else {
        final kind = quote
            ? ChatMarkdownBlockKind.quote
            : ChatMarkdownBlockKind.paragraph;
        if (kind != paragraphKind) flush();
        paragraphKind = kind;
        var start = quote ? prefix + 1 : 0;
        if (quote &&
            start < trimmed.length &&
            _space(trimmed.codeUnitAt(start))) {
          start++;
        }
        paragraph.add(trimmed.substring(start));
      }
      offset += line.length + (index + 1 < lines.length ? 1 : 0);
      index++;
    }
    flush();
    if (blocks.length > maxBlocks || inline.limited) return null;
    return ChatMarkdownDocument(blocks);
  }

  static String _stripHtmlCommentsOutsideFences(String source) {
    final buffer = StringBuffer();
    final lines = source.split('\n');
    ({int marker, int length})? activeFence;
    var inComment = false;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final trimmed = line.endsWith('\r')
          ? line.substring(0, line.length - 1)
          : line;
      if (activeFence != null) {
        buffer.write(line);
        if (i + 1 < lines.length) buffer.write('\n');
        if (_closes(trimmed, activeFence)) activeFence = null;
        continue;
      }
      if (!inComment) {
        final fence = _fence(trimmed);
        if (fence != null) {
          activeFence = fence;
          buffer.write(line);
          if (i + 1 < lines.length) buffer.write('\n');
          continue;
        }
      }
      var cursor = 0;
      var wroteAny = false;
      while (cursor < line.length) {
        if (inComment) {
          final end = line.indexOf('-->', cursor);
          if (end < 0) {
            cursor = line.length;
          } else {
            cursor = end + 3;
            inComment = false;
          }
        } else {
          final start = line.indexOf('<!--', cursor);
          if (start < 0) {
            final segment = _stripUnknownSelfClosingTags(
              line.substring(cursor),
            );
            if (segment.isNotEmpty) {
              buffer.write(segment);
              wroteAny = true;
            }
            cursor = line.length;
          } else {
            if (start > cursor) {
              final segment = _stripUnknownSelfClosingTags(
                line.substring(cursor, start),
              );
              if (segment.isNotEmpty) {
                buffer.write(segment);
                wroteAny = true;
              }
            }
            cursor = start + 4;
            inComment = true;
          }
        }
      }
      if (wroteAny || (!inComment && line.trim().isEmpty)) {
        if (i + 1 < lines.length) buffer.write('\n');
      }
    }
    return buffer.toString();
  }

  static String _stripUnknownSelfClosingTags(String text) {
    if (!text.contains('/>')) return text;
    return text.replaceAllMapped(_emptyPlaceholderTag, (match) {
      final raw = match.group(0)!;
      return _knownEmptyTag.hasMatch(raw) ? raw : '';
    });
  }

  static int _prefix(String line) {
    var start = 0;
    while (start < line.length && start < 3 && line.codeUnitAt(start) == 32) {
      start++;
    }
    return start;
  }

  static ({int marker, int length})? _fence(String line) {
    final start = _prefix(line);
    if (start >= line.length) return null;
    final marker = line.codeUnitAt(start);
    if (marker != 96 && marker != 126) return null;
    var end = start;
    while (end < line.length && line.codeUnitAt(end) == marker) {
      end++;
    }
    if (end - start < 3 || (marker == 96 && line.indexOf('`', end) >= 0)) {
      return null;
    }
    return (marker: marker, length: end - start);
  }

  static bool _closes(String line, ({int marker, int length}) opening) {
    final closing = _fence(line);
    if (closing == null ||
        closing.marker != opening.marker ||
        closing.length < opening.length) {
      return false;
    }
    return line.substring(_prefix(line) + closing.length).trim().isEmpty;
  }

  static ({String marker, String text})? _listItem(String line, int start) {
    if (start >= line.length) return null;
    final marker = line.codeUnitAt(start);
    final unordered = marker == 45 || marker == 42 || marker == 43;
    var end = start;
    if (unordered) {
      end++;
    } else {
      while (end < line.length &&
          end - start < 9 &&
          line.codeUnitAt(end) >= 48 &&
          line.codeUnitAt(end) <= 57) {
        end++;
      }
      if (end == start ||
          end >= line.length ||
          (line.codeUnitAt(end) != 46 && line.codeUnitAt(end) != 41)) {
        return null;
      }
      end++;
    }
    if (end >= line.length || !_space(line.codeUnitAt(end))) return null;
    return (
      marker: unordered ? '•' : line.substring(start, end),
      text: line.substring(end + 1),
    );
  }

  static bool _space(int unit) =>
      unit == 32 || unit == 9 || unit == 13 || unit == 10;
}

class _Token {
  const _Token(this.start, this.end, this.marker, {this.code = false});
  final int start;
  final int end;
  final String marker;
  final bool code;
}

class _InlineParser {
  var remaining = ChatMarkdownDocument.maxInlineTokens;
  bool limited = false;

  List<ChatMarkdownRun> parse(String text) {
    final delimiters = <_Token>[];
    for (var cursor = 0; cursor < text.length;) {
      final unit = text.codeUnitAt(cursor);
      if (unit == 92 && cursor + 1 < text.length) {
        cursor += 2;
        continue;
      }
      if (unit != 96 && unit != 42 && unit != 95 && unit != 10) {
        cursor++;
        continue;
      }
      if (--remaining < 0) {
        limited = true;
        return const [];
      }
      var end = cursor + 1;
      if (unit != 10) {
        while (end < text.length && text.codeUnitAt(end) == unit) {
          end++;
        }
      }
      delimiters.add(_Token(cursor, end, text.substring(cursor, end)));
      cursor = end;
    }
    final nextCode = <int, int>{};
    final byLength = <int, int>{};
    for (var index = delimiters.length - 1; index >= 0; index--) {
      final token = delimiters[index];
      if (token.marker == '\n') byLength.clear();
      if (!token.marker.startsWith('`')) continue;
      final length = token.end - token.start;
      final next = byLength[length];
      if (next != null) nextCode[index] = next;
      byLength[length] = index;
    }
    final tokens = <_Token>[];
    for (var index = 0; index < delimiters.length; index++) {
      final token = delimiters[index];
      final close = nextCode[index];
      if (close != null) {
        tokens.add(
          _Token(token.start, delimiters[close].end, token.marker, code: true),
        );
        index = close;
      } else if (const [
        '*',
        '**',
        '***',
        '_',
        '__',
        '___',
      ].contains(token.marker)) {
        tokens.add(token);
      }
    }
    final nextClose = <int, int>{};
    final closers = <String, int>{};
    for (var index = tokens.length - 1; index >= 0; index--) {
      final token = tokens[index];
      if (token.code) continue;
      final next = closers[token.marker];
      if (next != null && _canOpen(text, token)) nextClose[index] = next;
      if (_canClose(text, token)) closers[token.marker] = index;
    }
    final runs = <ChatMarkdownRun>[];
    void render(
      int first,
      int last,
      int start,
      int end,
      int depth,
      bool bold,
      bool italic,
    ) {
      var cursor = start;
      void plain(int finish) {
        if (finish > cursor) {
          runs.add(
            ChatMarkdownRun(
              text.substring(cursor, finish),
              bold: bold,
              italic: italic,
            ),
          );
        }
      }

      for (var index = first; index < last; index++) {
        final token = tokens[index];
        final close = nextClose[index];
        if (token.code) {
          plain(token.start);
          runs.add(
            ChatMarkdownRun(
              text.substring(
                token.start + token.marker.length,
                token.end - token.marker.length,
              ),
              bold: bold,
              italic: italic,
              code: true,
            ),
          );
          cursor = token.end;
        } else if (close != null &&
            close < last &&
            depth < ChatMarkdownDocument.maxInlineDepth) {
          plain(token.start);
          render(
            index + 1,
            close,
            token.end,
            tokens[close].start,
            depth + 1,
            bold || token.marker.length >= 2,
            italic || token.marker.length != 2,
          );
          cursor = tokens[close].end;
          index = close;
        }
      }
      plain(end);
    }

    render(0, tokens.length, 0, text.length, 0, false, false);
    return runs;
  }

  bool _canOpen(String text, _Token token) =>
      token.end < text.length &&
      !ChatMarkdownDocument._space(text.codeUnitAt(token.end)) &&
      (!token.marker.startsWith('_') ||
          token.start == 0 ||
          !_word(text.codeUnitAt(token.start - 1)));
  bool _canClose(String text, _Token token) =>
      token.start > 0 &&
      !ChatMarkdownDocument._space(text.codeUnitAt(token.start - 1)) &&
      (!token.marker.startsWith('_') ||
          token.end == text.length ||
          !_word(text.codeUnitAt(token.end)));
  bool _word(int unit) =>
      unit >= 128 ||
      (unit >= 48 && unit <= 57) ||
      (unit >= 65 && unit <= 90) ||
      (unit >= 97 && unit <= 122) ||
      unit == 95;
}
