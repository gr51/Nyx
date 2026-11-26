// 定义无会话模型依赖的消息与变量快照，并生成跨语言镜像校验值。
import 'dart:convert';
import 'dart:typed_data';

import 'kernel_protocol.dart';

final class KernelVariableTarget {
  KernelVariableTarget.fromJson(Map<String, Object?> value)
    : type = value['type'], messageId = value['messageId'], swipeId = value['swipeId'] {
    KernelProtocol.keys(value, {'type', 'messageId', 'swipeId'});
    if (type == 'chat' || type == 'character') {
      if (messageId != null || swipeId != null) {
        KernelProtocol.fail(KernelError.invalid);
      }
    } else if (type != 'message' || messageId is! String ||
        !KernelProtocol.token.hasMatch(messageId as String) || swipeId is! int ||
        (swipeId as int) < 0 || (swipeId as int) > 127) {
      KernelProtocol.fail(KernelError.invalid);
    }
  }

  final Object? type, messageId, swipeId;
  String get key => type == 'message' ? 'message:$messageId:$swipeId' : type as String;
  @override
  String toString() => 'KernelVariableTarget(<redacted>)';
}

final class KernelSnapshot {
  KernelSnapshot({required this.revision, required List<Map<String, Object?>> messages,
    required Map<String, Object?> variables})
    : messages = List.unmodifiable(
        (KernelProtocol.copyJson(messages) as List)
            .cast<Map<String, Object?>>(),
      ),
      variables = KernelProtocol.object(variables) {
    if (!KernelProtocol.revision(revision)) {
      KernelProtocol.fail(KernelError.invalid);
    }
    final ids = <String>{};
    for (final message in this.messages) {
      KernelProtocol.keys(message, {'id', 'role', 'name', 'mes', 'hidden', 'swipes', 'swipeId'});
      final id = message['id'];
      final swipes = message['swipes'];
      final swipeId = message['swipeId'];
      if (id is! String || !KernelProtocol.token.hasMatch(id) || !ids.add(id) ||
          !const {'system', 'user', 'assistant'}.contains(message['role']) ||
          message['name'] is! String || (message['name'] as String).length > 256 ||
          message['mes'] is! String || message['hidden'] is! bool || swipes is! List ||
          swipes.isEmpty || swipes.length > 128 || swipes.any((entry) => entry is! String) ||
          swipeId is! int || swipeId < 0 || swipeId >= swipes.length ||
          message['mes'] != swipes[swipeId]) {
        KernelProtocol.fail(KernelError.invalid);
      }
    }
    for (final entry in this.variables.entries) {
      if (entry.value is! Map<String, Object?> || !_validScope(entry.key)) {
        KernelProtocol.fail(KernelError.invalid);
      }
    }
    KernelProtocol.copyJson(toJson());
  }

  final int revision;
  final List<Map<String, Object?>> messages;
  final Map<String, Object?> variables;

  bool _validScope(String key) {
    if (key == 'chat' || key == 'character') {
      return true;
    }
    for (final message in messages) {
      final id = message['id'] as String;
      final swipes = message['swipes'] as List;
      for (var index = 0; index < swipes.length; index++) {
        if (key == 'message:$id:$index') {
          return true;
        }
      }
    }
    return false;
  }

  Map<String, Object?> toJson() => {
    'revision': revision, 'messages': messages, 'variables': variables,
  };

  Map<String, Object?> toWire() => {...toJson(), 'checksum': checksum};

  /// FNV-1a 32-bit 仅作漂移提示；宿主须校验 revision/opId，不能把它当安全 MAC。
  String get checksum {
    var hash = 0x811c9dc5;
    void add(List<int> bytes) {
      for (final byte in bytes) {
        hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
      }
    }

    // 类型标签 + 长度 + UTF-8，数值用 IEEE754 big-endian，避开 JSON 数字表示差异。
    void visit(Object? value) {
      if (value == null) {
        add([0]);
      } else if (value is bool) {
        add([value ? 2 : 1]);
      } else if (value is num) {
        add([3]);
        final bytes = ByteData(8)..setFloat64(0, value.toDouble());
        add(bytes.buffer.asUint8List());
      } else if (value is String) {
        add([4]);
        final bytes = utf8.encode(value);
        add((ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List());
        add(bytes);
      } else if (value is List) {
        add([5]);
        add((ByteData(4)..setUint32(0, value.length)).buffer.asUint8List());
        for (final entry in value) {
          visit(entry);
        }
      } else if (value is Map<String, Object?>) {
        add([6]);
        add((ByteData(4)..setUint32(0, value.length)).buffer.asUint8List());
        for (final key in value.keys.toList()..sort()) {
          visit(key);
          visit(value[key]);
        }
      }
    }

    visit(toJson());
    return hash.toRadixString(16).padLeft(8, '0');
  }
}
