// 将真实会话正文、选中回复和只读变量整理为有界卡片文档帧。
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'compatibility_failure.dart';
import 'frontend_document_detector.dart';

final _identifier = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
const _maxFrames = 16;
const _maxProjectionBytes = 1024 * 1024;

/// 移动端（mobile-safe）默认投影深度与原生活跃帧预算一致：最多 8 个活跃帧，
/// 超出预算的文档由宿主保留占位高度，滚动回收不伪造业务事件。
const compatibilityMobileMaxActiveFrames = 8;

bool isCompatibilityIdentifier(String value) => _identifier.hasMatch(value);

class CompatibilityMessage {
  CompatibilityMessage({
    required this.id,
    required this.text,
    this.selection = 0,
    this.messageIndex,
    List<String>? documents,
    Map<String, Map<String, Object?>> variables = const {},
  }) : documents = documents == null ? null : List.unmodifiable(documents),
       variablesJson = _encodeVariables(variables) {
    if (!isCompatibilityIdentifier(id) ||
        selection < 0 ||
        selection > 1023 ||
        (messageIndex != null &&
            (messageIndex! < 0 || messageIndex! > 1000000))) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    _boundedMessageBytes(text);
    final blocks = this.documents;
    if (blocks != null) {
      if (blocks.length > _maxFrames) {
        throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
      }
      var bytes = 0;
      for (final block in blocks) {
        bytes += _boundedMessageBytes(block);
        if (bytes > _maxProjectionBytes) {
          throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
        }
        final normalized = block
            .replaceAll('\r\n', '\n')
            .replaceAll('\r', '\n');
        if (detectFrontendDocument(block) != normalized.trim()) {
          throw const CompatibilityException(CompatibilityIssue.invalidInput);
        }
      }
    }
  }

  final String id;
  final String text;
  final int selection;
  final int? messageIndex;

  /// 已提取的独立文档。null 时从 text 识别；不把多块文档拼成共享 DOM。
  final List<String>? documents;

  /// 仅包含调用方实际持有的 global/character/chat/message 表，不补造缺失 owner。
  final String variablesJson;

  @override
  String toString() => 'CompatibilityMessage(<redacted>)';
}

class CompatibilityFrame {
  const CompatibilityFrame._({
    required this.messageId,
    required this.sourceMessageId,
    required this.document,
    required this.selection,
    required this.messageIndex,
    required this.variablesJson,
  });

  /// 独立文档帧地址，可与源消息地址不同。
  final String messageId;
  final String sourceMessageId;
  final String document;
  final int selection;
  final int? messageIndex;
  final String variablesJson;

  Map<String, Object> toPlatform() => {
    'id': messageId,
    'document': document,
    'selection': selection,
    'messageIndex': ?messageIndex,
    'variables': variablesJson,
  };

  bool sameAs(CompatibilityFrame other) =>
      messageId == other.messageId &&
      sourceMessageId == other.sourceMessageId &&
      document == other.document &&
      selection == other.selection &&
      messageIndex == other.messageIndex &&
      variablesJson == other.variablesJson;

  @override
  String toString() => 'CompatibilityFrame(<redacted>)';
}

class CompatibilityProjection {
  CompatibilityProjection({
    required List<CompatibilityMessage> messages,
    this.renderDepth = compatibilityMobileMaxActiveFrames,
    this.forwardStaticClickHandlers = false,
  }) : messages = List.unmodifiable(messages) {
    if (this.messages.length > 128) {
      throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
    }
    if (renderDepth < 0 ||
        renderDepth > 16 ||
        this.messages.map((message) => message.id).toSet().length !=
            this.messages.length) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    var textBytes = 0;
    var payloadBytes = 0;
    for (final message in this.messages) {
      final messageBytes = utf8.encode(message.text).length;
      final variableBytes = utf8.encode(message.variablesJson).length;
      textBytes += messageBytes;
      // 显式空文档列表仍持有正文和变量；有文档时按每帧的快照计价。
      final blocks = message.documents;
      if (blocks == null) {
        payloadBytes += messageBytes + variableBytes;
      } else if (blocks.isEmpty) {
        payloadBytes += variableBytes;
      } else {
        for (final block in blocks) {
          payloadBytes += utf8.encode(block).length + variableBytes;
        }
      }
      if (textBytes > _maxProjectionBytes ||
          payloadBytes > _maxProjectionBytes) {
        throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
      }
    }
  }

  final List<CompatibilityMessage> messages;

  /// 最近 N 条消息（包括非 HTML 消息）；0 表示不创建任何 iframe。
  final int renderDepth;

  /// 由静态宿主在挂载时选择，将真实点击的属性原文交还宿主解释。
  final bool forwardStaticClickHandlers;
  late final List<CompatibilityFrame> frames = _selectFrames();

  List<CompatibilityFrame> _selectFrames() {
    final start = messages.length > renderDepth
        ? messages.length - renderDepth
        : 0;
    final frames = <CompatibilityFrame>[];
    final ids = <String>{};
    var bytes = 0;
    for (final message in messages.skip(start)) {
      final documents =
          message.documents ?? detectFrontendDocuments(message.text);
      final variableBytes = utf8.encode(message.variablesJson).length;
      for (var index = 0; index < documents.length; index++) {
        final document = documents[index];
        bytes += utf8.encode(document).length + variableBytes;
        if (frames.length >= _maxFrames || bytes > _maxProjectionBytes) {
          throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
        }
        // 首块沿用既有帧地址；其余地址按源消息和块序号派生，正文更新不改地址。
        final id = index == 0
            ? message.id
            : 'block_${sha256.convert(utf8.encode('${message.id}:$index'))}';
        if (!ids.add(id)) {
          throw const CompatibilityException(CompatibilityIssue.invalidInput);
        }
        frames.add(
          CompatibilityFrame._(
            messageId: id,
            sourceMessageId: message.id,
            document: document,
            selection: message.selection,
            messageIndex: message.messageIndex,
            variablesJson: message.variablesJson,
          ),
        );
      }
    }
    return List.unmodifiable(frames);
  }

  bool sameAs(CompatibilityProjection other) =>
      forwardStaticClickHandlers == other.forwardStaticClickHandlers &&
      frames.length == other.frames.length &&
      List.generate(
        frames.length,
        (index) => index,
      ).every((index) => frames[index].sameAs(other.frames[index]));
}

int _boundedMessageBytes(String text) {
  if (text.length > compatibilityMaxMessageBytes) {
    throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
  }
  final bytes = utf8.encode(text).length;
  if (bytes > compatibilityMaxMessageBytes) {
    throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
  }
  return bytes;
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
    if (value == null ||
        value is bool ||
        value is String ||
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
