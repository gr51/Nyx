// 将真实会话正文、选中回复和只读变量整理为有界卡片文档帧。
// 定义与业务模型无关的有界文档投影，按正文、回复版本和只读变量识别更新。
import 'dart:convert';

import 'compatibility_failure.dart';
import 'frontend_document_detector.dart';

final _identifier = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

bool isCompatibilityIdentifier(String value) => _identifier.hasMatch(value);

class CompatibilityMessage {
  CompatibilityMessage({
    required this.id,
    required this.text,
    this.selection = 0,
    Map<String, Map<String, Object?>> variables = const {},
  }) : variablesJson = _encodeVariables(variables) {
    if (!isCompatibilityIdentifier(id) || selection < 0 || selection > 1023) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    if (text.length > compatibilityMaxMessageBytes ||
        utf8.encode(text).length > compatibilityMaxMessageBytes) {
      throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
    }
  }

  final String id;
  final String text;
  final int selection;

  /// 仅包含调用方实际持有的 global/character/chat/message 表，不补造缺失 owner。
  final String variablesJson;

  @override
  String toString() => 'CompatibilityMessage(<redacted>)';
}

class CompatibilityFrame {
  const CompatibilityFrame._({
    required this.messageId,
    required this.document,
    required this.selection,
    required this.variablesJson,
  });

  final String messageId;
  final String document;
  final int selection;
  final String variablesJson;

  Map<String, Object> toPlatform() => {
    'id': messageId,
    'document': document,
    'selection': selection,
    'variables': variablesJson,
  };

  bool sameAs(CompatibilityFrame other) =>
      messageId == other.messageId && document == other.document &&
      selection == other.selection && variablesJson == other.variablesJson;

  @override
  String toString() => 'CompatibilityFrame(<redacted>)';
}

class CompatibilityProjection {
  CompatibilityProjection({
    required List<CompatibilityMessage> messages,
    this.renderDepth = 4,
  }) : messages = List.unmodifiable(messages) {
    if (renderDepth < 0 || renderDepth > 16 ||
        messages.map((message) => message.id).toSet().length != messages.length) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    if (messages.length > 128) {
      throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
    }
    var bytes = 0;
    for (final message in messages) {
      bytes += utf8.encode(message.text).length +
          utf8.encode(message.variablesJson).length;
      if (bytes > 1024 * 1024) {
        throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
      }
    }
  }

  final List<CompatibilityMessage> messages;

  /// 最近 N 条消息（包括非 HTML 消息）；0 表示不创建任何 iframe。
  final int renderDepth;
  late final List<CompatibilityFrame> frames = _selectFrames();

  List<CompatibilityFrame> _selectFrames() {
    final start = messages.length > renderDepth
        ? messages.length - renderDepth : 0;
    return List.unmodifiable([
      for (final message in messages.skip(start))
        if (detectFrontendDocument(message.text) case final document?)
          CompatibilityFrame._(
            messageId: message.id,
            document: document,
            selection: message.selection,
            variablesJson: message.variablesJson,
          ),
    ]);
  }

  bool sameAs(CompatibilityProjection other) =>
      frames.length == other.frames.length &&
      List.generate(frames.length, (index) => index).every(
        (index) => frames[index].sameAs(other.frames[index]),
      );
}

String _encodeVariables(Map<String, Map<String, Object?>> tables) {
  const scopes = {'global', 'character', 'chat', 'message'};
  if (!tables.keys.every(scopes.contains)) {
    throw const CompatibilityException(CompatibilityIssue.invalidInput);
  }
  var count = 0;
  Object? copy(Object? value, int depth) {
    if (depth > 16 || ++count > 8192) {
      throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
    }
    if (value == null || value is bool || value is String ||
        value is num && value.isFinite) {
      return value;
    }
    if (value is List) {
      return [for (final child in value) copy(child, depth + 1)];
    }
    if (value is Map<String, Object?>) {
      final keys = value.keys.toList()..sort();
      return {for (final key in keys) key: copy(value[key], depth + 1)};
    }
    throw const CompatibilityException(CompatibilityIssue.invalidInput);
  }
  final encoded = jsonEncode(copy(tables, 0));
  if (utf8.encode(encoded).length > 64 * 1024) {
    throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
  }
  return encoded;
}
