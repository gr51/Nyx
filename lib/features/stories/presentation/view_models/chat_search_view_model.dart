// 管理会话显示文本的限量字面搜索、取消过期任务和匹配导航，不改写消息。
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

typedef ChatSearchMatch = ({int message, int start, int end});

final class ChatSearchViewModel extends ChangeNotifier {
  static const maxQueryLength = 256;
  static const maxMatches = 1000;
  static const maxScannedCodeUnits = 4 * 1024 * 1024;
  static const maxMessages = 20000;
  static const _chunkSize = 32768;

  List<String> _messages = const [];
  List<ChatSearchMatch> matches = const [];
  String query = '';
  int index = 0;
  bool searching = false;
  bool limited = false;
  int _generation = 0;
  Timer? _debounce;

  ChatSearchMatch? get current => matches.isEmpty ? null : matches[index];

  void replaceMessages(List<String> messages) {
    if (listEquals(_messages, messages)) return;
    _messages = List.of(messages);
    _schedule();
  }

  void setQuery(String value) {
    final bounded = value.substring(0, _safeBoundary(value, maxQueryLength));
    if (query == bounded) return;
    query = bounded;
    _schedule();
  }

  void _schedule() {
    final generation = ++_generation;
    _debounce?.cancel();
    matches = const [];
    index = 0;
    limited = false;
    searching = query.trim().isNotEmpty;
    if (searching) {
      _debounce = Timer(const Duration(milliseconds: 150), () {
        unawaited(_scan(generation, query, _messages));
      });
    }
    notifyListeners();
  }

  Future<void> _scan(
    int generation,
    String needle,
    List<String> messages,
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
    for (var message = 0; message < messages.length; message++) {
      if (generation != _generation) return;
      if (message == maxMessages || scanned == maxScannedCodeUnits) {
        capped = true;
        break;
      }
      final text = messages[message];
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
    limited = capped;
    searching = false;
    notifyListeners();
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
    final next = index + delta;
    if (next < 0 || next >= matches.length) return;
    index = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _generation++;
    _debounce?.cancel();
    super.dispose();
  }
}
