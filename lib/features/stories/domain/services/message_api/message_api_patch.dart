// 冻结消息补丁和创建草稿，复用公共变量及不透明数据边界并保留缺省字段。
import '../../models/chat_message.dart';
import '../../models/chat_opaque_data.dart';
import '../../variables/variable_values.dart';
import 'message_api_failure.dart';
import 'message_api_view_source.dart';

final class MessageApiPatch {
  MessageApiPatch({
    required this.messageId,
    this.role,
    this.name,
    this.hidden,
    this.message,
    this.createdAt,
    List<String>? swipes,
    this.swipeId,
    Map<String, Object?>? variables,
    List<Map<String, Object?>>? swipesData,
    List<Map<String, Object?>?>? swipeInfo,
    Map<String, Object?>? extra,
  }) : swipes = _swipes(swipes),
       variables = variables == null ? null : VariableValues(variables).entries,
       swipesData = _variables(swipesData),
       swipeInfo = _information(swipeInfo),
       extra = extra == null ? null : ChatOpaqueData.freeze(extra);

  static const maxSwipes = MessageApiViewSource.maxSwipes;

  final int messageId;
  final ChatMessageRole? role;
  final String? name;
  final bool? hidden;
  final String? message;
  final DateTime? createdAt;
  final List<String>? swipes;
  final int? swipeId;
  final Map<String, Object?>? variables;
  final List<Map<String, Object?>>? swipesData;
  final List<Map<String, Object?>?>? swipeInfo;
  /// Non-null replaces the selected candidate's public info, including `{}`.
  final Map<String, Object?>? extra;

  @override
  String toString() => 'MessageApiPatch(<redacted>)';
}

final class MessageApiDraft {
  const MessageApiDraft({required this.role, required this.patch});

  final ChatMessageRole role;
  // messageId is ignored for a draft; identity always comes from the host.
  final MessageApiPatch patch;
}

List<String>? _swipes(List<String>? values) {
  if (values == null) {
    return null;
  }
  if (values.length > MessageApiPatch.maxSwipes) {
    messageApiFail(MessageApiError.limit);
  }
  return List.unmodifiable(values);
}

List<Map<String, Object?>>? _variables(List<Map<String, Object?>>? values) {
  if (values == null) {
    return null;
  }
  if (values.length > MessageApiPatch.maxSwipes) {
    messageApiFail(MessageApiError.limit);
  }
  return List.unmodifiable([for (final value in values) VariableValues(value).entries]);
}

List<Map<String, Object?>?>? _information(List<Map<String, Object?>?>? values) {
  if (values == null) {
    return null;
  }
  if (values.length > MessageApiPatch.maxSwipes) {
    messageApiFail(MessageApiError.limit);
  }
  return List.unmodifiable([
    for (final value in values) value == null ? null : ChatOpaqueData.freeze(value),
  ]);
}
