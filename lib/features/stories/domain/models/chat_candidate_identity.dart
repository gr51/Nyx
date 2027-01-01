// 定义消息内候选的稳定身份、旧位置迁移及新增候选的独立身份分配。
import 'dart:math';

import 'chat_session_failure.dart';

abstract final class ChatCandidateIdentity {
  static const maxLength = 224;
  static final _pattern = RegExp(r'^candidate-[a-z0-9-]+$');

  /// 只在旧记录首次物化时按原位置迁移；之后移动和删除须携带既有身份。
  static List<String> resolve({
    required String messageId,
    required int count,
    List<String>? ids,
  }) {
    final values = ids ?? [
      for (var index = 0; index < count; index++)
        'candidate-$messageId-$index',
    ];
    if (values.length != count || values.toSet().length != count ||
        values.any((id) => id.length > maxLength ||
            _pattern.stringMatch(id) != id)) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
    return List<String>.unmodifiable(values);
  }

  /// 按槽位编辑保留已有身份；追加分配新身份。全量替换或缩短没有来源映射时
  /// 为全部新槽分配身份，避免猜测旧候选的来源并继承其授权。
  static List<String> forSlotUpdate(List<String> previous, int count, {
    bool replaceAll = false,
  }) {
    final result = <String>[
      if (!replaceAll && count >= previous.length) ...previous,
    ];
    while (result.length < count) {
      result.add(fresh([...previous, ...result]));
    }
    return List<String>.unmodifiable(result);
  }

  /// 新身份不使用当前下标，避免删除后追加复用已失效候选的身份。
  static String fresh(Iterable<String> existing) {
    final used = existing.toSet();
    final random = Random.secure();
    String id;
    do {
      final token = List.generate(16, (_) =>
          random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      id = 'candidate-$token';
    } while (used.contains(id));
    return id;
  }
}
