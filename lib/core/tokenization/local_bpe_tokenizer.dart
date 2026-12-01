// 使用内置 tiktoken 词表执行字节对合并，并缓存正文与预分词片段的确定计数。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/domain/services/text_token_counter.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_tokenizer.dart';

final class LocalBpeTokenizer implements TextTokenCounter, WorldbookTokenizer {
  LocalBpeTokenizer(this.encoding, String vocabulary)
    : _ranks = _readRanks(vocabulary),
      _pattern = RegExp(_patterns[encoding]!, unicode: true);

  final String encoding;
  final Map<String, int> _ranks;
  final RegExp _pattern;
  final _texts = <String, int>{};
  final _pieces = <String, int>{};
  var _cachedUnits = 0;

  @override
  bool get isExact => true;

  @override
  TokenCount count(String text) => TokenCount(countTokens(text), isExact: true);

  @override
  int countTokens(String text) {
    if (text.isEmpty) return 0;
    final hit = _texts.remove(text);
    if (hit != null) {
      _texts[text] = hit;
      return hit;
    }
    var count = 0;
    var end = 0;
    for (final match in _pattern.allMatches(text)) {
      if (match.start != end) throw StateError('Tokenizer segmentation failed');
      end = match.end;
      final piece = match[0]!;
      final cached = _pieces.remove(piece);
      final value = cached ?? _countBytes(latin1.decode(utf8.encode(piece)));
      count += value;
      // 巨型单词不进入片段缓存，正文缓存以 UTF-16 单位和条数双重限额。
      if (piece.length <= 256) {
        _pieces[piece] = value;
        if (_pieces.length > 8192) _pieces.remove(_pieces.keys.first);
      }
    }
    if (end != text.length) throw StateError('Tokenizer segmentation failed');
    if (text.length <= 262144) {
      _texts[text] = count;
      _cachedUnits += text.length;
      while (_cachedUnits > 524288 || _texts.length > 64) {
        final key = _texts.keys.first;
        _cachedUnits -= key.length;
        _texts.remove(key);
      }
    }
    return count;
  }

  int _countBytes(String bytes) {
    if (_ranks.containsKey(bytes)) return 1;
    final length = bytes.length;
    if (length < 2) return length;
    // 链表保存存活字节片段；堆按 rank、原始位置排序，保持左侧优先语义。
    final next = Int32List(length);
    final previous = Int32List(length);
    final ends = Int32List(length);
    final version = Int32List(length);
    final heap = _MergeHeap();
    for (var i = 0; i < length; i++) {
      next[i] = i + 1 < length ? i + 1 : -1;
      previous[i] = i - 1;
      ends[i] = i + 1;
    }
    void enqueue(int left) {
      if (left < 0) return;
      final right = next[left];
      if (right < 0) return;
      final rank = _ranks[bytes.substring(left, ends[right])];
      if (rank != null) {
        heap.add((rank, left, right, version[left], version[right]));
      }
    }

    for (var i = 0; i < length - 1; i++) {
      enqueue(i);
    }
    var count = length;
    while (heap.isNotEmpty) {
      final (_, left, right, leftVersion, rightVersion) = heap.removeFirst();
      if (next[left] != right ||
          version[left] != leftVersion ||
          version[right] != rightVersion) {
        continue;
      }
      ends[left] = ends[right];
      next[left] = next[right];
      if (next[right] >= 0) previous[next[right]] = left;
      next[right] = -1;
      version[left]++;
      version[right]++;
      count--;
      enqueue(previous[left]);
      enqueue(left);
    }
    return count;
  }

  static Map<String, int> _readRanks(String vocabulary) {
    final ranks = <String, int>{};
    for (final line in const LineSplitter().convert(vocabulary)) {
      final separator = line.indexOf(' ');
      if (separator <= 0) throw FormatException('Invalid tokenizer vocabulary');
      ranks[latin1.decode(base64.decode(line.substring(0, separator)))] =
          int.parse(line.substring(separator + 1));
    }
    return ranks;
  }
}

// Rust regex 的 Unicode White_Space 集合；Dart 的 \\s 包含 BOM 且不含 NEL。
const _ws = r'\t\n\v\f\r \u0085   -     　';
const _contraction =
    r"(?:'[sSſ]|'[tT]|'[rR][eE]|'[vV][eE]|'[mM]|'[lL]{2}|'[dD])?";
const _patterns = {
  'o200k_base':
      r'[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]*[\p{Ll}\p{Lm}\p{Lo}\p{M}]+' +
      _contraction +
      r'|[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]+[\p{Ll}\p{Lm}\p{Lo}\p{M}]*' +
      _contraction +
      r'|\p{N}{1,3}| ?[^' +
      _ws +
      r'\p{L}\p{N}]+[\r\n/]*|[' +
      _ws +
      r']*[\r\n]+|[' +
      _ws +
      r']+(?![^' +
      _ws +
      r'])|[' +
      _ws +
      r']+',
  'cl100k_base':
      r"'(?:[sSſdDmMtT]|[lL]{2}|[vV][eE]|[rR][eE])|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}{1,3}| ?[^" +
      _ws +
      r'\p{L}\p{N}]+[\r\n]*|[' +
      _ws +
      r']+$|[' +
      _ws +
      r']*[\r\n]|[' +
      _ws +
      r']+(?![^' +
      _ws +
      r'])|[' +
      _ws +
      r']',
};

typedef _Merge = (int, int, int, int, int);

final class _MergeHeap {
  final _items = <_Merge>[];
  bool get isNotEmpty => _items.isNotEmpty;
  bool _before(_Merge a, _Merge b) =>
      a.$1 < b.$1 || a.$1 == b.$1 && a.$2 < b.$2;

  void add(_Merge value) {
    var index = _items.length;
    _items.add(value);
    while (index > 0) {
      final parent = (index - 1) ~/ 2;
      if (!_before(value, _items[parent])) break;
      _items[index] = _items[parent];
      index = parent;
    }
    _items[index] = value;
  }

  _Merge removeFirst() {
    final first = _items.first;
    final last = _items.removeLast();
    if (_items.isEmpty) return first;
    var index = 0;
    while (index * 2 + 1 < _items.length) {
      var child = index * 2 + 1;
      if (child + 1 < _items.length &&
          _before(_items[child + 1], _items[child])) {
        child++;
      }
      if (!_before(_items[child], last)) break;
      _items[index] = _items[child];
      index = child;
    }
    _items[index] = last;
    return first;
  }
}
