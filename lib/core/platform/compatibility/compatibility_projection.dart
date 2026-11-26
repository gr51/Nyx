// 定义与聊天模型无关的消息投影及最近楼层渲染深度，限制传入总量。
import 'dart:convert';

import 'compatibility_failure.dart';
import 'frontend_document_detector.dart';

final _identifier = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

bool isCompatibilityIdentifier(String value) => _identifier.hasMatch(value);

class CompatibilityMessage {
  CompatibilityMessage({required this.id, required this.text}) {
    if (!isCompatibilityIdentifier(id)) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    if (text.length > compatibilityMaxMessageBytes ||
        utf8.encode(text).length > compatibilityMaxMessageBytes) {
      throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
    }
  }

  final String id;
  final String text;

  @override
  String toString() => 'CompatibilityMessage(<redacted>)';
}

class CompatibilityFrame {
  const CompatibilityFrame._({required this.messageId, required this.document});

  final String messageId;
  final String document;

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
      bytes += utf8.encode(message.text).length;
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
        ? messages.length - renderDepth
        : 0;
    return List.unmodifiable([
      for (final message in messages.skip(start))
        if (detectFrontendDocument(message.text) case final document?)
          CompatibilityFrame._(messageId: message.id, document: document),
    ]);
  }
}
