// 流式分离回复开头的思考标签块，仅保留有界的前导空白与未决标签前缀。
import '../models/chat_failure.dart';
import '../models/chat_generation_event.dart';

/// 连续的前导思考块按标签配对，进入正文后保留代码和卡片原文。
/// Consume each returned batch in order before adding another delta.
final class ChatReasoningSplitter {
  ChatReasoningSplitter({this.maxInputCodeUnits = 512 * 1024})
    : assert(maxInputCodeUnits > 0);

  /// Also bounds leading whitespace, which must be retained until the opening
  /// tag is decided to preserve an ordinary reply byte-for-byte. The transport
  /// uses its content byte cap, so this does not impose a smaller input limit.
  final int maxInputCodeUnits;
  static const _openings = ['<think>', '<thinking>', '<thought>'];
  late String _closing;
  late RegExp _closingPattern;
  final _leading = StringBuffer();
  String _pending = '';
  _ReasoningStage _stage = _ReasoningStage.prefix;
  int _inputCodeUnits = 0;
  bool _closed = false;
  bool _hasContent = false;

  bool get hasContent => _hasContent;

  List<ChatGenerationEvent> add(String text) {
    if (_closed || text.isEmpty) {
      return const [];
    }
    if (text.length > maxInputCodeUnits - _inputCodeUnits) {
      throw const ChatFailure(ChatFailureKind.responseTooLarge);
    }
    _inputCodeUnits += text.length;
    final events = <ChatGenerationEvent>[];
    var remaining = text;
    while (remaining.isNotEmpty) {
      if (_stage == _ReasoningStage.separator) {
        remaining = remaining.trimLeft();
        if (remaining.isEmpty) return events;
        _stage = _ReasoningStage.prefix;
      }
      if (_stage == _ReasoningStage.prefix) {
        if (_pending.isEmpty) {
          final trimmed = remaining.trimLeft();
          _leading.write(
            remaining.substring(0, remaining.length - trimmed.length),
          );
          remaining = trimmed;
        }
        var position = 0;
        while (position < remaining.length) {
          _pending += remaining[position++];
          final prefix = _pending.toLowerCase();
          if (_openings.contains(prefix)) {
            _closing = '</${prefix.substring(1)}';
            _closingPattern = RegExp(_closing, caseSensitive: false);
            _stage = _ReasoningStage.reasoning;
            _leading.clear();
            _pending = '';
            break;
          }
          if (!_openings.any((tag) => tag.startsWith(prefix))) {
            _stage = _ReasoningStage.body;
            _content(
              '${_leading.toString()}$_pending${remaining.substring(position)}',
              events,
            );
            _leading.clear();
            _pending = '';
            return events;
          }
        }
        if (_stage == _ReasoningStage.prefix) return events;
        remaining = remaining.substring(position);
      }
      if (_stage == _ReasoningStage.reasoning) {
        final combined = _pending + remaining;
        final closing = _closingPattern.firstMatch(combined);
        if (closing == null) {
          // Only a suffix that could still become the closing tag is held back.
          var held = _closing.length - 1;
          if (held > combined.length) {
            held = combined.length;
          }
          while (held > 0 &&
              !_closing.startsWith(
                combined.substring(combined.length - held).toLowerCase(),
              )) {
            held--;
          }
          final ready = combined.substring(0, combined.length - held);
          _pending = combined.substring(combined.length - held);
          if (ready.isNotEmpty) {
            events.add(ChatReasoningDelta(ready));
          }
          return events;
        }
        final end = closing.start;
        if (end > 0) {
          events.add(ChatReasoningDelta(combined.substring(0, end)));
        }
        _pending = '';
        _stage = _ReasoningStage.separator;
        remaining = combined.substring(closing.end);
        continue;
      }
      _content(remaining, events);
      break;
    }
    return events;
  }

  /// An undecided opening is ordinary text. Once opened, even an unfinished
  /// closing-tag prefix stays reasoning; no thought can become reply history.
  List<ChatGenerationEvent> close() {
    if (_closed) {
      return const [];
    }
    _closed = true;
    final events = <ChatGenerationEvent>[];
    switch (_stage) {
      case _ReasoningStage.prefix:
        _content('${_leading.toString()}$_pending', events);
      case _ReasoningStage.reasoning:
        if (_pending.isNotEmpty) {
          events.add(ChatReasoningDelta(_pending));
        }
      case _ReasoningStage.separator:
      case _ReasoningStage.body:
        break;
    }
    _leading.clear();
    _pending = '';
    return events;
  }

  void _content(String text, List<ChatGenerationEvent> events) {
    if (text.isNotEmpty) {
      _hasContent = true;
      events.add(ChatTextDelta(text));
    }
  }
}

enum _ReasoningStage { prefix, reasoning, separator, body }

final _thoughtTag = RegExp(
  r'<(/?)(think(?:ing)?|thought)(?:\s+[^<>]*)?>',
  caseSensitive: false,
);
final _codeOrThought = RegExp(
  r'^ {0,3}(`{3,}|~{3,})([^\r\n]*)|(`+)|' + _thoughtTag.pattern,
  caseSensitive: false,
  multiLine: true,
);

/// 旧回复和预填开标签的回复按可见区间清理，不改写存档或代码示例。
String stripVisibleThoughtTags(String source) {
  if (!source.contains('<') || !_thoughtTag.hasMatch(source)) return source;
  String? fence;
  var inline = 0;
  String? thought;
  var start = 0;
  var protectedEnd = 0;
  final out = StringBuffer();
  for (final token in _codeOrThought.allMatches(source)) {
    final marker = token[1];
    if (marker != null) {
      if (fence == null) {
        fence = marker;
        inline = 0;
      } else if (marker.startsWith(fence) && token[2]!.trim().isEmpty) {
        fence = null;
        protectedEnd = token.end;
      }
      continue;
    }
    if (fence != null) continue;
    if (token[3] case final ticks?) {
      if (inline == 0) {
        inline = ticks.length;
      } else if (inline == ticks.length) {
        inline = 0;
        protectedEnd = token.end;
      }
      continue;
    }
    if (inline != 0) continue;
    final name = token[5]!.toLowerCase();
    if (token[4]!.isEmpty) {
      if (thought != null) continue;
      out.write(source.substring(start, token.start));
      thought = name;
    } else if (thought == name ||
        (thought == null && start == 0 && protectedEnd == 0)) {
      thought = null;
      start = token.end;
    }
  }
  if (thought != null) return out.toString().trimLeft();
  if (start == 0) return source;
  out.write(source.substring(start));
  return out.toString().trimLeft();
}
