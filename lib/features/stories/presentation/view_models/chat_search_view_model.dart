// 管理会话显示文本的限量字面搜索，按消息标识保留命中位置。
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

typedef ChatSearchMatch = ({int message, int start, int end});
typedef ChatSearchRow = ({Object? id, String text});

final class ChatSearchViewModel extends ChangeNotifier {
  static const maxQueryLength = 256;
  static const maxMatches = 1000;
  static const maxScannedCodeUnits = 4 * 1024 * 1024;
  static const maxMessages = 20000;
  static const _chunkSize = 32768;

  List<ChatSearchRow> _rows = const [];
  List<ChatSearchMatch> matches = const [];
  String query = '';
  int index = 0;
  bool searching = false;
  bool limited = false;
  int _generation = 0;
  Timer? _debounce;
  bool _disposed = false;
  ({Object id, String text, int start, int end})? _anchor;
  int? _pendingMessage;

  ChatSearchMatch? get current => matches.isEmpty ? null : matches[index];

  // 重扫时先把旧命中映射到新位置；正文未变时保留原高亮。
  ({int message, Object? id, ChatSearchMatch? match})? get location {
    if (current case final match?) {
      return (message: match.message, id: _rows[match.message].id, match: match);
    }
    final anchor = _anchor;
    final message = _pendingMessage;
    if (anchor == null || message == null) return null;
    return (
      message: message,
      id: anchor.id,
      match: _rows[message].text == anchor.text
          ? (message: message, start: anchor.start, end: anchor.end)
          : null,
    );
  }

  void replaceMessages(List<String> messages) => replaceRows([
    for (final text in messages) (id: null, text: text),
  ]);

  void replaceRows(List<ChatSearchRow> rows) {
    if (listEquals(_rows, rows)) return;
    if (current case final match?) {
      final row = _rows[match.message];
      final id = row.id;
      _anchor = id == null
          ? null
          : (id: id, text: row.text, start: match.start, end: match.end);
    }
    _rows = List.of(rows);
    final anchor = _anchor;
    final message = anchor == null
        ? -1
        : _rows.indexWhere((row) => row.id == anchor.id);
    _pendingMessage = message < 0 ? null : message;
    _schedule();
  }

  void setQuery(String value) {
    final bounded = value.substring(0, _safeBoundary(value, maxQueryLength));
    if (_disposed || query == bounded) return;
    query = bounded;
    _anchor = null;
    _pendingMessage = null;
    _schedule();
  }

  void _schedule() {
    if (_disposed) return;
    final generation = ++_generation;
    _debounce?.cancel();
    matches = const [];
    index = 0;
    limited = false;
    searching = query.trim().isNotEmpty;
    if (searching) {
      _debounce = Timer(const Duration(milliseconds: 150), () {
        unawaited(_scan(generation, query, _rows));
      });
    }
    notifyListeners();
  }

  Future<void> _scan(
    int generation,
    String needle,
    List<ChatSearchRow> rows,
  ) async {
    final pattern = RegExp(
      RegExp.escape(needle),
      caseSensitive: false,
      unicode: true,
    );
    final found = <ChatSearchMatch>[];
    var capped = false;
    var scanned = 0;
    search:
    for (var message = 0; message < rows.length; message++) {
      if (generation != _generation) return;
      if (message == maxMessages || scanned == maxScannedCodeUnits) {
        capped = true;
        break;
      }
      final text = rows[message].text;
      final textLimit = math.min(text.length, maxScannedCodeUnits - scanned);
      var cursor = 0;
      while (cursor < textLimit) {
        if (generation != _generation) return;
        final boundary = _safeBoundary(
          text,
          math.min(cursor + _chunkSize, textLimit),
        );
        if (boundary == cursor) break;
        final end = _safeBoundary(
          text,
          math.min(boundary + needle.length, textLimit),
        );
        var next = boundary;
        for (final match in pattern.allMatches(text.substring(cursor, end))) {
          final start = cursor + match.start;
          if (start >= boundary) break;
          if (found.length == maxMatches) {
            capped = true;
            break search;
          }
          final finish = cursor + match.end;
          found.add((message: message, start: start, end: finish));
          next = math.max(next, finish);
        }
        cursor = next;
        await Future<void>.delayed(Duration.zero);
      }
      scanned += textLimit;
      if (textLimit < text.length) {
        capped = true;
        break;
      }
      if (text.isEmpty && message % 128 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    if (generation != _generation) return;
    matches = found;
    _restoreSelection(rows, found);
    limited = capped;
    searching = false;
    notifyListeners();
  }

  void _restoreSelection(
    List<ChatSearchRow> rows,
    List<ChatSearchMatch> found,
  ) {
    final anchor = _anchor;
    _anchor = null;
    _pendingMessage = null;
    if (anchor == null) return;
    int? nearestInRow;
    var distance = maxScannedCodeUnits + 1;
    for (final (position, match) in found.indexed) {
      if (rows[match.message].id != anchor.id) continue;
      if (match.start == anchor.start && match.end == anchor.end) {
        index = position;
        return;
      }
      final nextDistance = (match.start - anchor.start).abs();
      if (nextDistance < distance) {
        nearestInRow = position;
        distance = nextDistance;
      }
    }
    index = nearestInRow ?? 0;
  }

  int _safeBoundary(String text, int limit) {
    var end = math.min(text.length, limit);
    if (end > 0 &&
        end < text.length &&
        text.codeUnitAt(end - 1) >= 0xD800 &&
        text.codeUnitAt(end - 1) <= 0xDBFF &&
        text.codeUnitAt(end) >= 0xDC00 &&
        text.codeUnitAt(end) <= 0xDFFF) {
      end--;
    }
    return end;
  }

  void step(int delta) {
    if (_disposed) return;
    final next = index + delta;
    if (next < 0 || next >= matches.length) return;
    index = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _debounce?.cancel();
    super.dispose();
  }
}
