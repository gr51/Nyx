// 从消息中识别完整 HTML 或显式围栏片段，交给既有离线渲染器。
const compatibilityMaxMessageBytes = 1024 * 1024;

/// 单文档调用方仍取首块；多文档投影使用同一套识别和预算规则。
String? detectFrontendDocument(
  String message, {
  bool extractFromMessage = false,
}) => detectFrontendDocuments(
  message,
  extractFromMessage: extractFromMessage,
).firstOrNull;

/// A complete interactive HTML fragment and its source range inside a message.
typedef FrontendDocumentSegment = ({
  int start,
  int end,
  String source,
  String document,
});

/// Finds the first complete interactive HTML fragment outside Markdown code.
/// Its source remains in the original message; callers can place the sandbox at
/// the same position while rendering surrounding Markdown natively.
FrontendDocumentSegment? detectInteractiveFrontendSegment(String message) {
  if (message.length > compatibilityMaxMessageBytes) return null;
  final source = message;
  final normalized = _normalizeLines(source);
  final excluded = <({int start, int end})>[];
  // Scan original code units so ranges stay valid for callers slicing the message.
  final normalizedToOriginal = List<int>.filled(normalized.length + 1, 0);
  var originalIndex = 0;
  for (var i = 0; i < normalized.length; i++) {
    normalizedToOriginal[i] = originalIndex;
    if (source.codeUnitAt(originalIndex) == 0x0d &&
        originalIndex + 1 < source.length &&
        source.codeUnitAt(originalIndex + 1) == 0x0a) {
      originalIndex += 2;
    } else {
      originalIndex++;
    }
  }
  normalizedToOriginal[normalized.length] = originalIndex;
  for (final block in _fencedBlocks(normalized)) {
    excluded.add((
      start: normalizedToOriginal[block.start],
      end: block.end == null ? source.length : normalizedToOriginal[block.end!],
    ));
  }
  for (final inline in _inlineCodeRangesOutsideFences(normalized)) {
    excluded.add((
      start: normalizedToOriginal[inline.start],
      end: normalizedToOriginal[inline.end],
    ));
  }
  excluded.sort((left, right) => left.start.compareTo(right.start));
  ({int start, int end})? excludedRangeAt(int offset) {
    var low = 0;
    var high = excluded.length - 1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      final range = excluded[mid];
      if (offset < range.start) {
        high = mid - 1;
      } else if (offset >= range.end) {
        low = mid + 1;
      } else {
        return range;
      }
    }
    return null;
  }

  bool excludedAt(int offset) => excludedRangeAt(offset) != null;

  // 记录遇到的紧邻顶层 <style>…</style> 区间，避免为每个容器重复回溯和整串 toLowerCase。
  final leadingStyles = <({int start, int end})>[];

  var cursor = 0;
  while (cursor < source.length) {
    final start = source.indexOf('<', cursor);
    if (start < 0) return null;
    cursor = start + 1;
    if (excludedAt(start) || source.startsWith('<!--', start)) continue;
    final opening = _tagName.matchAsPrefix(source, start + 1);
    if (opening == null || opening[1]!.isNotEmpty) continue;
    final firstName = opening[2]!.toLowerCase();
    if (firstName == 'style') {
      final styleOpenEnd = _readTagEnd(source, opening.end);
      if (styleOpenEnd != null && !styleOpenEnd.selfClosing) {
        final close = _rawTextEnds['style']!.allMatches(
          source,
          styleOpenEnd.end,
        ).firstOrNull;
        if (close != null) {
          final closeEnd = source.indexOf('>', close.start);
          if (closeEnd >= 0) {
            leadingStyles.add((start: start, end: closeEnd + 1));
            cursor = closeEnd + 1;
          }
        }
      }
      continue;
    }
    if (!_htmlContainerTags.contains(firstName) ||
        _voidTags.contains(firstName)) {
      continue;
    }
    final firstEnd = _readTagEnd(source, opening.end);
    if (firstEnd == null || firstEnd.selfClosing) continue;

    final stack = <String>[firstName];
    var scan = firstEnd.end;
    while (scan < source.length && stack.isNotEmpty) {
      final next = source.indexOf('<', scan);
      if (next < 0) break;
      final excludedRange = excludedRangeAt(next);
      if (excludedRange != null) {
        scan = excludedRange.end;
        continue;
      }
      if (source.startsWith('<!--', next)) {
        final commentEnd = _commentEnd.allMatches(source, next + 4).firstOrNull;
        if (commentEnd == null) break;
        scan = commentEnd.end;
        continue;
      }
      final tag = _tagName.matchAsPrefix(source, next + 1);
      if (tag == null) {
        scan = next + 1;
        continue;
      }
      final tagName = tag[2]!.toLowerCase();
      final closing = tag[1]!.isNotEmpty;
      final rawEnd = _rawTextEnds[tagName];
      if (!closing && rawEnd != null) {
        final close = rawEnd.firstMatch(source.substring(tag.end));
        if (close == null) break;
        final closeStart = tag.end + close.start;
        final closeEnd = source.indexOf('>', closeStart);
        if (closeEnd < 0) break;
        scan = closeEnd + 1;
        final match = stack.lastIndexOf(tagName);
        if (match >= 0) stack.removeRange(match, stack.length);
        continue;
      }
      final tagEnd = _readTagEnd(source, tag.end);
      if (tagEnd == null) break;
      scan = tagEnd.end;
      if (_voidTags.contains(tagName)) continue;
      if (!closing && !tagEnd.selfClosing) {
        stack.add(tagName);
      } else if (closing) {
        final match = stack.lastIndexOf(tagName);
        if (match >= 0) stack.removeRange(match, stack.length);
      }
    }
    if (stack.isNotEmpty || excludedAt(start)) continue;
    // 预设正则常把状态栏输出为「<style>…</style><div>…</div>」、「<div>…</div><style>…</style>」
    // 或尾部附带「<script>…</script>」：把紧邻的前置样式与后置样式/脚本并入同一片段。
    var segmentStart = start;
    for (var i = leadingStyles.length - 1; i >= 0; i--) {
      final styleRange = leadingStyles[i];
      if (styleRange.end > segmentStart) continue;
      var onlySpace = true;
      for (var p = styleRange.end; p < segmentStart; p++) {
        if (!_space(source.codeUnitAt(p))) {
          onlySpace = false;
          break;
        }
      }
      if (!onlySpace) break;
      segmentStart = styleRange.start;
    }
    var segmentEnd = scan;
    while (segmentEnd < source.length) {
      var next = segmentEnd;
      while (next < source.length && _space(source.codeUnitAt(next))) {
        next++;
      }
      if (next >= source.length || source.codeUnitAt(next) != 0x3c) break;
      if (excludedAt(next)) break;
      final trailing = _tagName.matchAsPrefix(source, next + 1);
      if (trailing == null || trailing[1]!.isNotEmpty) break;
      final trailingName = trailing[2]!.toLowerCase();
      if (trailingName != 'style' && trailingName != 'script') break;
      final trailingOpenEnd = _readTagEnd(source, trailing.end);
      if (trailingOpenEnd == null || trailingOpenEnd.selfClosing) break;
      final close = _rawTextEnds[trailingName]!
          .allMatches(source, trailingOpenEnd.end)
          .firstOrNull;
      if (close == null) break;
      final closeEnd = source.indexOf('>', close.start);
      if (closeEnd < 0) break;
      segmentEnd = closeEnd + 1;
    }
    final fragment = source.substring(segmentStart, segmentEnd);
    final hasStyledRoot =
        (firstName == 'div' ||
            firstName == 'section' ||
            firstName == 'article') &&
        firstEnd.hasStyle;
    // 可交互片段、自带样式/脚本的展示型片段（状态栏、信息面板），或带内联样式的容器+折叠块交给沙箱渲染。
    if (!_interactiveMarkup.hasMatch(fragment) &&
        !_authoredMarkup.hasMatch(fragment) &&
        !(hasStyledRoot && _detailsMarkup.hasMatch(fragment))) {
      continue;
    }
    final document = _documentFromCandidate(fragment);
    if (document == null) continue;
    return (
      start: segmentStart,
      end: segmentEnd,
      source: fragment,
      document: document,
    );
  }
  return null;
}

final _detailsMarkup = RegExp(r'<details(?:\s|>)', caseSensitive: false);

final _authoredMarkup = RegExp(r'<(?:style|script)\b', caseSensitive: false);

final _interactiveMarkup = RegExp(
  r'<(?:button|input|select|textarea|form)\b|<[^>]+\bon[a-z][a-z0-9:_-]*\s*=',
  caseSensitive: false,
);

/// 按消息中的围栏顺序提取独立文档，不执行脚本、不合并不同文档的 DOM。
/// 裸文档必须独占消息；无法识别的内容保留为普通正文。
List<String> detectFrontendDocuments(
  String message, {
  bool extractFromMessage = false,
}) {
  final source = _normalizeLines(message);
  final leftTrimmed = source.trimLeft();
  final rawStart = source.length - leftTrimmed.length;
  int? fenceStart = leftTrimmed.startsWith('<') ? null : 0;
  final raw = _documentFromCandidate(
    leftTrimmed,
    onStandaloneFence: (index) => fenceStart = rawStart + index,
  );
  if (raw != null) return List.unmodifiable([raw]);
  // 接连出现或不完整的裸根不能改走围栏分支，误挂载其中的文本。
  final firstFence = fenceStart;
  if (firstFence == null || _rawRootStart.hasMatch(leftTrimmed)) {
    return const [];
  }

  final documents = <String>[];
  for (final block in _fencedBlocks(source, from: firstFence)) {
    final end = block.end;
    if (end == null) continue;
    final document = _documentFromCandidate(
      source.substring(block.start, end),
      explicitHtml: block.explicitHtml,
    );
    if (document == null) continue;
    documents.add(document);
  }
  return List.unmodifiable(documents);
}

String _normalizeLines(String source) =>
    source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

final _fenceLine = RegExp(r'^ {0,3}(`{3,}|~{3,})([^\n]*)', multiLine: true);
final _infoToken = RegExp(r'^[ \t]*([^ \t]+)');
final _blankFenceSuffix = RegExp(r'^[ \t]*$');
typedef _FencedBlock = ({int start, int? end, bool explicitHtml});

/// 消息内的围栏代码块起止区间（含围栏行本身），供卡片正文折叠与前端文档识别复用同一套边界规则。
typedef FrontendFencedBlockRange = ({
  int fenceStart,
  int contentStart,
  int? contentEnd,
  int? fenceEnd,
  bool explicitHtml,
});

typedef _FenceEvent = ({
  int start,
  int end,
  String marker,
  String suffix,
  bool atLineStart,
});

// 预设/角色正则常把整块围栏 HTML 直接替换到正文末尾（无前导换行），
// 仅在紧跟完整 HTML 根时视为行内开启围栏，不影响普通行内代码。
final _inlineHtmlFenceOpen = RegExp(
  r'(`{3,}|~{3,})([ \t]*(?:html\b[^\n]*)?)\n(?=[ \t]*(?:<!doctype\b|<html\b))',
  caseSensitive: false,
);

Iterable<RegExpMatch> _physicalFenceLines(String source, int from) sync* {
  for (final line in _fenceLine.allMatches(source, from)) {
    // 正则的多行模式也识别 Unicode 分隔符；围栏只使用归一化后的换行。
    if (line.start == 0 || source.codeUnitAt(line.start - 1) == 0x0a) {
      yield line;
    }
  }
}

List<_FenceEvent> _fenceCandidates(String source, int from) {
  final events = <_FenceEvent>[
    for (final line in _physicalFenceLines(source, from))
      (
        start: line.start,
        end: line.end,
        marker: line[1]!,
        suffix: line[2]!,
        atLineStart: true,
      ),
  ];
  final lineStarts = {for (final event in events) event.start};
  var addedInline = false;
  for (final match in _inlineHtmlFenceOpen.allMatches(source, from)) {
    if (lineStarts.contains(match.start)) continue;
    if (match.start == 0 || source.codeUnitAt(match.start - 1) == 0x0a) {
      continue;
    }
    final marker = match[1]!;
    if (source.codeUnitAt(match.start - 1) == marker.codeUnitAt(0)) continue;
    events.add((
      start: match.start,
      end: match.end - 1,
      marker: marker,
      suffix: match[2]!,
      atLineStart: false,
    ));
    addedInline = true;
  }
  if (addedInline) {
    events.sort((a, b) => a.start.compareTo(b.start));
  }
  return events;
}

/// 扫描消息中的围栏代码块区间（支持标准行首围栏与正则紧贴正文插入的行内 HTML 文档围栏）。
/// 返回的偏移量均对应输入 [source] 的原始 UTF-16 索引。
Iterable<FrontendFencedBlockRange> scanFrontendFencedBlocks(
  String source, {
  int from = 0,
}) sync* {
  final normalized = _normalizeLines(source);
  final toOriginal = _normalizedToOriginalOffsets(source, normalized);
  final normalizedFrom = from <= 0
      ? 0
      : _originalToNormalizedOffset(toOriginal, from);
  String? opening;
  var fenceStart = 0;
  var contentStart = 0;
  var explicitHtml = false;
  for (final line in _fenceCandidates(normalized, normalizedFrom)) {
    final marker = line.marker;
    final suffix = line.suffix;
    if (opening == null) {
      if (marker[0] == '`' && suffix.contains('`')) continue;
      opening = marker;
      fenceStart = line.start;
      final language = _infoToken.firstMatch(suffix)?[1]?.toLowerCase();
      explicitHtml = language == 'html';
      contentStart = line.end == normalized.length ? line.end : line.end + 1;
    } else if (line.atLineStart &&
        marker[0] == opening[0] &&
        marker.length >= opening.length &&
        _blankFenceSuffix.hasMatch(suffix)) {
      yield (
        fenceStart: toOriginal[fenceStart],
        contentStart: toOriginal[contentStart],
        contentEnd: toOriginal[line.start],
        fenceEnd: toOriginal[line.end],
        explicitHtml: explicitHtml,
      );
      opening = null;
    }
  }
  if (opening != null) {
    yield (
      fenceStart: toOriginal[fenceStart],
      contentStart: toOriginal[contentStart],
      contentEnd: null,
      fenceEnd: null,
      explicitHtml: explicitHtml,
    );
  }
}

List<int> _normalizedToOriginalOffsets(String source, String normalized) {
  final map = List<int>.filled(normalized.length + 1, 0);
  var originalIndex = 0;
  for (var i = 0; i < normalized.length; i++) {
    map[i] = originalIndex;
    if (source.codeUnitAt(originalIndex) == 0x0d &&
        originalIndex + 1 < source.length &&
        source.codeUnitAt(originalIndex + 1) == 0x0a) {
      originalIndex += 2;
    } else {
      originalIndex++;
    }
  }
  map[normalized.length] = originalIndex;
  return map;
}

int _originalToNormalizedOffset(List<int> toOriginal, int originalOffset) {
  var low = 0;
  var high = toOriginal.length - 1;
  while (low < high) {
    final mid = (low + high) >> 1;
    if (toOriginal[mid] < originalOffset) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  return low;
}

Iterable<_FencedBlock> _fencedBlocks(String source, {int from = 0}) sync* {
  String? opening;
  var start = 0;
  var eligible = false;
  var explicitHtml = false;
  for (final line in _fenceCandidates(source, from)) {
    final marker = line.marker;
    final suffix = line.suffix;
    if (opening == null) {
      if (marker[0] == '`' && suffix.contains('`')) continue;
      opening = marker;
      final language = _infoToken.firstMatch(suffix)?[1]?.toLowerCase();
      explicitHtml = language == 'html';
      // 酒馆助手按“反引号围栏 + 完整 HTML 文档”渲染界面，不限制围栏语言；
      // 内容仍由 _documentFromCandidate 校验完整根结构。
      eligible = true;
      start = line.end == source.length ? line.end : line.end + 1;
    } else if (line.atLineStart &&
        marker[0] == opening[0] &&
        marker.length >= opening.length &&
        _blankFenceSuffix.hasMatch(suffix)) {
      if (eligible) {
        yield (start: start, end: line.start, explicitHtml: explicitHtml);
      }
      opening = null;
    }
  }
  if (opening != null && eligible) {
    yield (start: start, end: null, explicitHtml: explicitHtml);
  }
}

final _rawRootStart = RegExp(
  r'^<(?:!doctype(?=[\t\n\f >])|html(?=[\t\n\f />]))',
  caseSensitive: false,
);
final _doctypeStart = RegExp(
  r'<!doctype[\t\n\f ]+html(?=[\t\n\f >])',
  caseSensitive: false,
);
final _rootClose = RegExp(r'</html[\t\n\f ]*>', caseSensitive: false);
final _tagName = RegExp(r'(/?)([a-zA-Z][^\t\n\f />=<]*)');
const _visibleTags = {
  'a',
  'article',
  'aside',
  'blockquote',
  'button',
  'canvas',
  'details',
  'div',
  'figure',
  'footer',
  'form',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'header',
  'hr',
  'img',
  'input',
  'label',
  'li',
  'main',
  'nav',
  'ol',
  'p',
  'picture',
  'pre',
  'section',
  'select',
  'span',
  'summary',
  'svg',
  'table',
  'textarea',
  'ul',
  'video',
};
Iterable<({int start, int end})> _inlineCodeRangesOutsideFences(
  String source,
) sync* {
  final fenced = _fencedBlocks(source).toList(growable: false);
  var fenceIndex = 0;
  var cursor = 0;
  while (cursor < source.length) {
    while (fenceIndex < fenced.length &&
        (fenced[fenceIndex].end ?? source.length) <= cursor) {
      fenceIndex++;
    }
    final block = fenceIndex < fenced.length ? fenced[fenceIndex] : null;
    if (block != null && cursor >= block.start) {
      cursor = block.end ?? source.length;
      continue;
    }
    final nextFence = block?.start ?? source.length;
    final boundary = source.indexOf('`', cursor);
    if (boundary < 0 || boundary >= nextFence) {
      cursor = nextFence;
      continue;
    }
    var markerEnd = boundary + 1;
    while (markerEnd < nextFence && source.codeUnitAt(markerEnd) == 0x60) {
      markerEnd++;
    }
    final marker = source.substring(boundary, markerEnd);
    var close = source.indexOf(marker, markerEnd);
    while (close >= 0 &&
        close < nextFence &&
        close + marker.length < source.length &&
        source.codeUnitAt(close + marker.length) == 0x60) {
      close = source.indexOf(marker, close + marker.length);
    }
    if (close < 0 || close >= nextFence) {
      cursor = markerEnd;
      continue;
    }
    yield (start: boundary, end: close + marker.length);
    cursor = close + marker.length;
  }
}

final _rawTextEnds = {
  for (final name in {
    'script',
    'template',
    'style',
    'textarea',
    'title',
    'xmp',
    'iframe',
    'noembed',
    'noframes',
  })
    name: RegExp('</$name(?=[\\t\\n\\f />])', caseSensitive: false),
};
final _commentEnd = RegExp(r'--!?>');

const _voidTags = {
  'area',
  'base',
  'br',
  'col',
  'embed',
  'hr',
  'img',
  'input',
  'link',
  'meta',
  'param',
  'source',
  'track',
  'wbr',
};

// 只跟踪裸片段的顶层间隙。元素内的围栏只是 HTML 内容；
// 未知自定义包装标签（如 <Gui>）内的围栏仍按独立卡片提取。
const _htmlContainerTags = {
  ..._visibleTags,
  'html',
  'head',
  'body',
  'template',
  'math',
};

class _StandaloneBoundary {
  _StandaloneBoundary(String source)
    : _lines = _fenceCandidates(source, 0).iterator {
    _hasLine = _lines.moveNext();
  }

  final Iterator<_FenceEvent> _lines;
  late bool _hasLine;
  final _parents = <(String, int?)>[];
  final _nearest = <String, int>{};

  int? fenceBetween(int from, int to) {
    while (_hasLine && _lines.current.start < to) {
      final line = _lines.current;
      _hasLine = _lines.moveNext();
      if (line.start >= from && _parents.isEmpty) return line.start;
    }
    return null;
  }

  void read(String name, {required bool closing, required bool selfClosing}) {
    if (!_htmlContainerTags.contains(name)) return;
    if (closing) {
      final level = _nearest[name];
      if (level == null) return;
      final template = _nearest['template'];
      if (template != null && level < template) return;
      while (_parents.length > level) {
        final (parent, previous) = _parents.removeLast();
        if (previous == null) {
          _nearest.remove(parent);
        } else {
          _nearest[parent] = previous;
        }
      }
    } else if (!_voidTags.contains(name) &&
        !(selfClosing &&
            (name == 'svg' ||
                name == 'math' ||
                _nearest.containsKey('svg') ||
                _nearest.containsKey('math')))) {
      _parents.add((name, _nearest[name]));
      _nearest[name] = _parents.length - 1;
    }
  }
}

/// 仅辨别文档边界和已有的片段形态，不构建 DOM，也不校验执行权限。
String? _documentFromCandidate(
  String candidate, {
  bool explicitHtml = false,
  void Function(int)? onStandaloneFence,
}) {
  final source = candidate.trim();
  if (!source.startsWith('<')) return null;
  final boundary = onStandaloneFence != null && !_rawRootStart.hasMatch(source)
      ? _StandaloneBoundary(source)
      : null;
  var cursor = 0;
  var lastMarkupEnd = 0;
  var doctypeEnd = 0;
  // 文档开头允许空白与注释；浏览器同样接受注释位于 doctype 之前。
  var preludeEnd = 0;
  var preludeCommentsOnly = true;
  var templateDepth = 0;
  var root = false;
  var head = false;
  var body = false;
  var bodyClosed = false;
  var visible = false;
  var style = false;
  var script = false;
  var styledWrapper = false;
  var details = false;
  while (cursor < source.length) {
    final start = source.indexOf('<', cursor);
    final fence = boundary?.fenceBetween(
      cursor,
      start == -1 ? source.length : start,
    );
    if (fence != null) {
      onStandaloneFence!(fence);
      return null;
    }
    if (start == -1) break;
    cursor = start + 1;
    if (source.startsWith('<!--', start)) {
      if (preludeCommentsOnly &&
          source.substring(preludeEnd, start).trim().isNotEmpty) {
        preludeCommentsOnly = false;
      }
      final content = start + 4;
      if (source.startsWith('>', content)) {
        cursor = content + 1;
      } else if (source.startsWith('->', content)) {
        cursor = content + 2;
      } else {
        final end = _commentEnd.allMatches(source, content).firstOrNull;
        if (end == null) return null;
        cursor = end.end;
      }
      lastMarkupEnd = cursor;
      if (preludeCommentsOnly) preludeEnd = cursor;
      continue;
    }
    final doctype = _doctypeStart.matchAsPrefix(source, start);
    if (doctype != null) {
      if (!preludeCommentsOnly ||
          doctypeEnd != 0 ||
          source.substring(preludeEnd, start).trim().isNotEmpty) {
        return null;
      }
      final end = _readDoctypeEnd(source, doctype.end);
      if (end == null) return null;
      doctypeEnd = preludeEnd = cursor = lastMarkupEnd = end;
      continue;
    }
    if (source.startsWith('<!', start) || source.startsWith('<?', start)) {
      // 非文档类型声明按普通标记边界略过；不借它隐藏后续根。
      final end = source.indexOf('>', cursor + 1);
      if (end == -1) return null;
      cursor = lastMarkupEnd = end + 1;
      preludeCommentsOnly = false;
      continue;
    }
    final nameMatch = _tagName.matchAsPrefix(source, cursor);
    if (nameMatch == null) continue;
    final closing = nameMatch[1]!.isNotEmpty;
    final name = nameMatch[2]!.toLowerCase();
    final tag = _readTagEnd(source, nameMatch.end);
    if (tag == null) return null;
    cursor = lastMarkupEnd = tag.end;
    boundary?.read(name, closing: closing, selfClosing: tag.selfClosing);
    final wasPreludeOnly = preludeCommentsOnly;
    preludeCommentsOnly = false;

    if (name == 'html') {
      if (closing) {
        return root &&
                templateDepth == 0 &&
                (head || body) &&
                cursor == source.length &&
                _rootClose.matchAsPrefix(source, start)?.end == cursor
            ? source
            : null;
      }
      if (root ||
          tag.selfClosing ||
          templateDepth != 0 ||
          !wasPreludeOnly ||
          source.substring(preludeEnd, start).trim().isNotEmpty) {
        return null;
      }
      root = true;
      continue;
    }
    if (doctypeEnd != 0 && !root) return null;
    if (name == 'plaintext') return null;
    final rawEnd = _rawTextEnds[name];
    if (!closing && rawEnd != null) {
      final end = rawEnd.allMatches(source, cursor).firstOrNull;
      if (end == null) return null;
      cursor = end.start;
    }
    if (name == 'template') {
      if (!closing) {
        templateDepth++;
      } else if (templateDepth > 0) {
        templateDepth--;
      }
    }
    if (templateDepth > 0) continue;
    if (name == 'head') {
      if (!root || (!closing && (head || body))) return null;
      if (!closing) head = true;
    } else if (name == 'body') {
      if (closing) {
        if (!body || bodyClosed || (!root && cursor != source.length)) {
          return null;
        }
        bodyClosed = true;
      } else {
        if (body || (!root && start != 0)) return null;
        body = true;
      }
    } else if (!closing) {
      visible |= _visibleTags.contains(name);
      style |= name == 'style';
      script |= name == 'script';
      details |= name == 'details';
      styledWrapper |=
          start == 0 &&
          (name == 'div' || name == 'section' || name == 'article') &&
          tag.hasStyle;
    }
  }
  if (root ||
      doctypeEnd != 0 ||
      templateDepth != 0 ||
      (onStandaloneFence != null && lastMarkupEnd != source.length)) {
    return null;
  }
  if (!(body ||
      (explicitHtml && (visible || style)) ||
      ((style || script) && visible) ||
      (styledWrapper && details))) {
    return null;
  }
  final bodyHtml = body
      ? '$source${bodyClosed ? '' : '</body>'}'
      : '<body>$source</body>';
  return '<!doctype html><html><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width, initial-scale=1">'
      '</head>$bodyHtml</html>';
}

bool _space(int unit) =>
    unit == 0x09 ||
    unit == 0x0a ||
    unit == 0x0c ||
    unit == 0x0d ||
    unit == 0x20;

int? _readDoctypeEnd(String source, int index) {
  while (index < source.length) {
    final unit = source.codeUnitAt(index++);
    if (unit == 0x3e) return index;
    if (unit == 0x3c) return null;
    if (unit == 0x22 || unit == 0x27) {
      while (index < source.length && source.codeUnitAt(index) != unit) {
        final quoted = source.codeUnitAt(index++);
        if (quoted == 0x3c || quoted == 0x3e) return null;
      }
      index++;
    }
  }
  return null;
}

({int end, bool hasStyle, bool selfClosing})? _readTagEnd(
  String source,
  int index,
) {
  var hasStyle = false;
  while (index < source.length) {
    final unit = source.codeUnitAt(index);
    if (_space(unit)) {
      index++;
      continue;
    }
    if (unit == 0x3e || (unit == 0x2f && source.startsWith('/>', index))) {
      return (
        end: index + (unit == 0x3e ? 1 : 2),
        hasStyle: hasStyle,
        selfClosing: unit == 0x2f,
      );
    }
    final start = index;
    while (index < source.length) {
      final char = source.codeUnitAt(index);
      if (_space(char) || char == 0x3d || char == 0x3e || char == 0x2f) break;
      if (char == 0x3c || char == 0x22 || char == 0x27) return null;
      index++;
    }
    if (index == start) return null;
    final nameEnd = index;
    while (index < source.length && _space(source.codeUnitAt(index))) {
      index++;
    }
    if (index == source.length || source.codeUnitAt(index) != 0x3d) continue;
    hasStyle |=
        nameEnd - start == 5 &&
        source.substring(start, nameEnd).toLowerCase() == 'style';
    index++;
    while (index < source.length && _space(source.codeUnitAt(index))) {
      index++;
    }
    if (index == source.length) return null;
    final quote = source.codeUnitAt(index);
    if (quote == 0x22 || quote == 0x27) {
      index = source.indexOf(String.fromCharCode(quote), index + 1);
      if (index == -1) return null;
      index++;
    } else {
      final valueStart = index;
      while (index < source.length) {
        final char = source.codeUnitAt(index);
        if (_space(char) || char == 0x3e) break;
        if (char == 0x3c || char == 0x22 || char == 0x27) return null;
        index++;
      }
      if (index == valueStart) return null;
    }
  }
  return null;
}
