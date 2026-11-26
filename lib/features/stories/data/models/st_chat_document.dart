// 独立保存 ST 聊天头、消息及每个 swipe 的纯数据，保留未知键与缺省键以支持语义往返。
import '../../domain/models/chat_transfer_failure.dart';
import '../services/st_chat_wire_value.dart';

/// Wire data only: not a Nyx session document and not a prompt message model.
/// Unknown fields (including nested extension data) remain inert JSON values.
final class StChatDocument {
  StChatDocument({
    required this.header,
    required List<StChatMessage> messages,
  }) : messages = _messages(messages);

  final StChatHeader header;
  final List<StChatMessage> messages;

  static List<StChatMessage> _messages(List<StChatMessage> messages) {
    if (messages.length > StChatWireLimits.maxMessages) {
      StChatWireValue.fail(ChatTransferIssue.tooLarge);
    }
    if (messages.isEmpty) {
      StChatWireValue.fail(ChatTransferIssue.unsupported);
    }
    return List<StChatMessage>.unmodifiable(messages);
  }

  @override
  String toString() => 'StChatDocument(messages: ${messages.length}, <redacted>)';
}

final class StChatHeader {
  StChatHeader.fromJson(Map<String, Object?> fields, {this.sourceLineNumber})
    : fields = _validated(fields);

  final Map<String, Object?> fields;
  /// Read-only provenance, never written into the JSON object.
  final int? sourceLineNumber;

  static Map<String, Object?> _validated(Map<String, Object?> value) {
    final fields = StChatWireValue.object(value);
    if (fields['chat_metadata'] is! Map<String, Object?>) {
      StChatWireValue.fail(ChatTransferIssue.malformed);
    }
    // Current ST headers may omit the deprecated user/character names.
    for (final key in ['user_name', 'character_name']) {
      if (fields.containsKey(key)) {
        final name = fields[key];
        if (name != null && name is! String) {
          StChatWireValue.fail(ChatTransferIssue.malformed);
        }
        if (name is String && name.length > StChatWireLimits.maxNameLength) {
          StChatWireValue.fail(ChatTransferIssue.tooLarge);
        }
      }
    }
    return fields;
  }

  @override
  String toString() => 'StChatHeader(<redacted>)';
}

final class StChatMessage {
  StChatMessage.fromJson(Map<String, Object?> fields, {this.sourceLineNumber})
    : fields = _validated(fields);

  /// Immutable original key set: absent, null and empty are not normalized.
  final Map<String, Object?> fields;
  final int? sourceLineNumber;

  String get text => fields['mes'] as String;
  String? get name => fields['name'] as String?;
  bool get isUser => fields['is_user'] == true;
  bool get isSystem => fields['is_system'] == true;
  bool get isHidden => isSystem || fields['is_hidden'] == true;
  bool get isNarrator => effectiveExtra?['type'] == 'narrator';
  bool get isComment => effectiveExtra?['type'] == 'comment';
  int get selectedSwipeIndex => fields['swipe_id'] as int? ?? 0;
  Map<String, Object?>? get extra => fields['extra'] as Map<String, Object?>?;

  List<String> get swipes => fields['swipes'] == null
      ? List<String>.unmodifiable([text])
      : List<String>.unmodifiable((fields['swipes'] as List).cast<String>());

  /// These arrays may contain null slots or be shorter than swipes.
  List<Object?>? get swipeInfo => fields['swipe_info'] as List<Object?>?;
  List<Object?>? get variables => fields['variables'] as List<Object?>?;

  Map<String, Object?>? get selectedSwipeInfo {
    final values = swipeInfo;
    return values == null || selectedSwipeIndex >= values.length
        ? null : values[selectedSwipeIndex] as Map<String, Object?>?;
  }

  Object? get selectedVariables {
    final values = variables;
    return values == null || selectedSwipeIndex >= values.length
        ? null : values[selectedSwipeIndex];
  }

  /// ST/JSR exposes the selected swipe_info object, falling back to extra.
  Map<String, Object?>? get effectiveExtra => selectedSwipeInfo ?? extra;

  static Map<String, Object?> _validated(Map<String, Object?> value) {
    final fields = StChatWireValue.object(value);
    final text = fields['mes'];
    if (text is! String || text.contains('\u0000')) {
      StChatWireValue.fail(ChatTransferIssue.malformed);
    }
    if (text.length > StChatWireLimits.maxTextLength) {
      StChatWireValue.fail(ChatTransferIssue.tooLarge);
    }
    final name = fields['name'];
    if (name != null && name is! String) {
      StChatWireValue.fail(ChatTransferIssue.malformed);
    }
    if (name is String && name.length > StChatWireLimits.maxNameLength) {
      StChatWireValue.fail(ChatTransferIssue.tooLarge);
    }
    for (final key in ['is_user', 'is_system', 'is_hidden']) {
      if (fields[key] != null && fields[key] is! bool) {
        StChatWireValue.fail(ChatTransferIssue.malformed);
      }
    }
    final extra = fields['extra'];
    if (extra != null && extra is! Map<String, Object?>) {
      StChatWireValue.fail(ChatTransferIssue.malformed);
    }
    final swipes = fields['swipes'];
    if (swipes != null) {
      if (swipes is! List) {
        StChatWireValue.fail(ChatTransferIssue.malformed);
      }
      _count(swipes);
      for (final swipe in swipes) {
        if (swipe is! String || swipe.contains('\u0000')) {
          StChatWireValue.fail(ChatTransferIssue.malformed);
        }
        if (swipe.length > StChatWireLimits.maxTextLength) {
          StChatWireValue.fail(ChatTransferIssue.tooLarge);
        }
      }
    }
    final index = fields['swipe_id'];
    if (index != null) {
      if (index is! int || index < 0) {
        StChatWireValue.fail(ChatTransferIssue.malformed);
      }
      if (index >= StChatWireLimits.maxSwipes) {
        StChatWireValue.fail(ChatTransferIssue.tooLarge);
      }
      // Preserve independently stored arrays, even if a saved selection no
      // longer has a corresponding text candidate. mes remains authoritative.
    }
    for (final key in ['swipe_info', 'variables']) {
      final values = fields[key];
      if (values == null) {
        continue;
      }
      if (values is! List) {
        StChatWireValue.fail(ChatTransferIssue.malformed);
      }
      _count(values);
      if (key == 'swipe_info' && values.any(
        (entry) => entry != null && entry is! Map<String, Object?>,
      )) {
        StChatWireValue.fail(ChatTransferIssue.malformed);
      }
    }
    return fields;
  }

  static void _count(List<Object?> values) {
    if (values.length > StChatWireLimits.maxSwipes) {
      StChatWireValue.fail(ChatTransferIssue.tooLarge);
    }
  }

  @override
  String toString() => 'StChatMessage(<redacted>)';
}
