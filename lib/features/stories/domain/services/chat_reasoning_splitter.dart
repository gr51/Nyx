// 流式分离回复开头的思考标签块，仅保留有界的前导空白与未决标签前缀。
import '../models/chat_failure.dart';
import '../models/chat_generation_event.dart';

/// One leading, case-insensitive `<think>` block; later tags are ordinary text.
/// Consume each returned batch in order before adding another delta.
final class ChatReasoningSplitter {
  ChatReasoningSplitter({this.maxInputCodeUnits = 512 * 1024})
    : assert(maxInputCodeUnits > 0);

  /// Also bounds leading whitespace, which must be retained until the opening
  /// tag is decided to preserve an ordinary reply byte-for-byte. The transport
  /// uses its content byte cap, so this does not impose a smaller input limit.
  final int maxInputCodeUnits;
  static const _opening = '<think>';
  static const _closing = '</think>';
  static final _closingPattern = RegExp(_closing, caseSensitive: false);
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
    if (_stage == _ReasoningStage.prefix) {
      if (_pending.isEmpty) {
        final trimmed = remaining.trimLeft();
        _leading.write(remaining.substring(0, remaining.length - trimmed.length));
        remaining = trimmed;
      }
      var position = 0;
      while (position < remaining.length && _pending.length < _opening.length) {
        final character = remaining[position];
        if (character.toLowerCase() != _opening[_pending.length]) {
          _stage = _ReasoningStage.body;
          _content(
            '${_leading.toString()}$_pending${remaining.substring(position)}',
            events,
          );
          _leading.clear();
          _pending = '';
          return events;
        }
        _pending += character;
        position++;
      }
      if (_pending.length < _opening.length) {
        return events;
      }
      _stage = _ReasoningStage.reasoning;
      _leading.clear();
      _pending = '';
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
      remaining = combined.substring(end + _closing.length);
    }
    if (_stage == _ReasoningStage.separator) {
      remaining = remaining.trimLeft();
      if (remaining.isEmpty) {
        return events;
      }
      _stage = _ReasoningStage.body;
    }
    _content(remaining, events);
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
