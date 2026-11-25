// 管理会话采样表单三态草稿及数字校验，不修改共享预设。
import 'package:flutter/foundation.dart';
import '../../domain/models/chat_sampling_overrides.dart';

enum ChatSamplingMode { inherit, value, omit }
final class ChatSamplingDraft extends ChangeNotifier {
  ChatSamplingDraft(ChatSamplingOverrides initial) {
    for (final field in ChatSamplingField.values) {
      modes[field] = !initial.fields.containsKey(field) ? ChatSamplingMode.inherit
          : initial.fields[field] == null ? ChatSamplingMode.omit : ChatSamplingMode.value;
      text[field] = initial.fields[field]?.toString() ?? '';
    }
  }
  final modes = <ChatSamplingField, ChatSamplingMode>{};
  final text = <ChatSamplingField, String>{};
  void mode(ChatSamplingField field, ChatSamplingMode value) { modes[field] = value; notifyListeners(); }
  void edit(ChatSamplingField field, String value) { text[field] = value; notifyListeners(); }
  void reset() { for (final field in ChatSamplingField.values) { modes[field] = ChatSamplingMode.inherit; } notifyListeners(); }
  ChatSamplingOverrides? get value {
    final values = <ChatSamplingField, num?>{};
    for (final field in ChatSamplingField.values) {
      switch (modes[field]!) {
        case ChatSamplingMode.inherit: break;
        case ChatSamplingMode.omit: values[field] = null;
        case ChatSamplingMode.value:
          final source = text[field]!.trim();
          final number = field == ChatSamplingField.maxTokens ? int.tryParse(source) : double.tryParse(source);
          if (number == null) return null;
          values[field] = number;
      }
    }
    final result = ChatSamplingOverrides(values);
    return result.valid ? result : null;
  }
}
