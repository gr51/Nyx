// 将真实会话正文、选中回复和只读变量整理为有界卡片文档帧。
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'sandbox_failure.dart';
import 'frontend_document_detector.dart';

final _identifier = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

/// 移动端（mobile-safe）默认投影深度与原生活跃帧预算一致：最多 8 个活跃帧，
/// 超出预算的文档由宿主保留占位高度，滚动回收不伪造业务事件。
const compatibilityMobileMaxActiveFrames = 8;

bool isCompatibilityIdentifier(String value) => _identifier.hasMatch(value);

class SandboxMessage {
  SandboxMessage({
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
        (messageIndex != null && messageIndex! < 0)) {
      throw const SandboxException(SandboxIssue.invalidInput);
    }
    final blocks = this.documents;
    if (blocks != null) {
      for (final block in blocks) {
        final normalized = block
            .replaceAll('\r\n', '\n')
            .replaceAll('\r', '\n');
        if (detectFrontendDocument(block) != normalized.trim()) {
          throw const SandboxException(SandboxIssue.invalidInput);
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
  String toString() => 'SandboxMessage(<redacted>)';
}

class SandboxFrame {
  const SandboxFrame._({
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

  bool sameAs(SandboxFrame other) =>
      messageId == other.messageId &&
      sourceMessageId == other.sourceMessageId &&
      document == other.document &&
      selection == other.selection &&
      messageIndex == other.messageIndex &&
      variablesJson == other.variablesJson;

  @override
  String toString() => 'SandboxFrame(<redacted>)';
}

class SandboxProjection {
  SandboxProjection({
    required List<SandboxMessage> messages,
    this.renderDepth = compatibilityMobileMaxActiveFrames,
    this.forwardStaticClickHandlers = false,
    this.onlyFrameIndex,
    this.onlyFrameId,
  }) : messages = List.unmodifiable(messages) {
    if (renderDepth < 0 ||
        (onlyFrameIndex != null && onlyFrameIndex! < 0) ||
        (onlyFrameId != null && !isCompatibilityIdentifier(onlyFrameId!)) ||
        this.messages.map((message) => message.id).toSet().length !=
            this.messages.length) {
      throw const SandboxException(SandboxIssue.invalidInput);
    }
  }

  final List<SandboxMessage> messages;

  /// 最近 N 条消息（包括非 HTML 消息）；0 表示不创建任何 iframe。
  final int renderDepth;

  /// 由静态宿主在挂载时选择，将真实点击的属性原文交还宿主解释。
  final bool forwardStaticClickHandlers;

  /// When set, expose only this frame from the projection. The source message
  /// and document order remain unchanged for frame identity and script checks.
  final int? onlyFrameIndex;

  /// 按稳定帧 ID 选择单帧；当同消息内较早块被显示正则移除时，其余块身份不漂移。
  final String? onlyFrameId;
  late final List<SandboxFrame> frames = _selectFrames();
  late final List<SandboxFrame> allFrames = _selectFrames(filter: false);

  List<SandboxFrame> _selectFrames({bool filter = true}) {
    final start = messages.length > renderDepth
        ? messages.length - renderDepth
        : 0;
    final frames = <SandboxFrame>[];
    final ids = <String>{};
    for (final message in messages.skip(start)) {
      final documents =
          message.documents ?? detectFrontendDocuments(message.text);
      final contentOccurrences = <String, int>{};
      for (var index = 0; index < documents.length; index++) {
        final document = documents[index];
        // 按源消息 ID + 规范化文档内容哈希（含重复内容出现序号）派生稳定帧 ID，
        // 避免前序块因 maxDepth 消失时后续图片/状态卡下标前移导致 iframe 重建。
        final normalized = document
            .replaceAll('\r\n', '\n')
            .replaceAll('\r', '\n')
            .trim();
        final contentHash = sha256.convert(utf8.encode(normalized)).toString();
        final occurrence = contentOccurrences.update(
          contentHash,
          (count) => count + 1,
          ifAbsent: () => 0,
        );
        final id =
            'block_${sha256.convert(utf8.encode('${message.id}:$occurrence:$contentHash'))}';
        if (!ids.add(id)) {
          throw const SandboxException(SandboxIssue.invalidInput);
        }
        frames.add(
          SandboxFrame._(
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
    final List<SandboxFrame> selected;
    if (!filter) {
      selected = frames;
    } else if (onlyFrameId != null) {
      selected = [
        for (final frame in frames)
          if (frame.messageId == onlyFrameId) frame,
      ];
    } else if (onlyFrameIndex != null) {
      selected = onlyFrameIndex! < frames.length
          ? [frames[onlyFrameIndex!]]
          : const <SandboxFrame>[];
    } else {
      selected = frames;
    }
    return List.unmodifiable(selected);
  }

  bool sameAs(SandboxProjection other) =>
      renderDepth == other.renderDepth &&
      forwardStaticClickHandlers == other.forwardStaticClickHandlers &&
      onlyFrameIndex == other.onlyFrameIndex &&
      onlyFrameId == other.onlyFrameId &&
      messages.length == other.messages.length &&
      List.generate(messages.length, (index) => index).every(
        (index) => _sameMessage(messages[index], other.messages[index]),
      ) &&
      frames.length == other.frames.length &&
      List.generate(
        frames.length,
        (index) => index,
      ).every((index) => frames[index].sameAs(other.frames[index]));

  bool _sameMessage(SandboxMessage left, SandboxMessage right) {
    if (left.id != right.id ||
        left.text != right.text ||
        left.selection != right.selection ||
        left.messageIndex != right.messageIndex ||
        left.variablesJson != right.variablesJson) {
      return false;
    }
    final leftDocuments = left.documents;
    final rightDocuments = right.documents;
    if (leftDocuments == null || rightDocuments == null) {
      return leftDocuments == null && rightDocuments == null;
    }
    return leftDocuments.length == rightDocuments.length &&
        List.generate(
          leftDocuments.length,
          (index) => index,
        ).every((index) => leftDocuments[index] == rightDocuments[index]);
  }
}

String _encodeVariables(Map<String, Map<String, Object?>> tables) {
  const scopes = {'global', 'character', 'chat', 'message'};
  if (!tables.keys.every(scopes.contains)) {
    throw const SandboxException(SandboxIssue.invalidInput);
  }
  Object? copy(Object? value, int depth) {
    if (depth > 256) {
      throw const SandboxException(SandboxIssue.inputTooLarge);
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
    throw const SandboxException(SandboxIssue.invalidInput);
  }

  return jsonEncode(copy(tables, 0));
}
