// 严格读写 v15 的稀疏会话覆盖与回合的完整冻结采样。
import 'package:nyx/domain/models/sampling_parameters.dart';
import '../../domain/models/chat_sampling_overrides.dart';

abstract final class ChatSamplingMapper {
  static Map<String, Object?> write(ChatSamplingOverrides value) {
    if (!value.valid) throw const FormatException('Invalid sampling values');
    return {for (final entry in value.fields.entries) entry.key.name: entry.value};
  }

  static ChatSamplingOverrides read(Object? value) {
    if (value is! Map<String, Object?>) throw const FormatException('Invalid sampling');
    final result = <ChatSamplingField, num?>{};
    for (final entry in value.entries) {
      final field = ChatSamplingField.values.where((field) => field.name == entry.key).firstOrNull;
      final number = entry.value;
      if (field == null || (number != null && number is! num)) throw const FormatException('Invalid sampling field');
      result[field] = number as num?;
    }
    final overrides = ChatSamplingOverrides(result);
    if (!overrides.valid) throw const FormatException('Invalid sampling values');
    return overrides;
  }

  static Map<String, Object?>? frozen(SamplingParameters? value) {
    if (value == null) return null;
    if (!value.isValid || value.maxTokens == null && !value.omitMaxTokens) {
      throw const FormatException('Unresolved sampling');
    }
    return {'temperature': value.temperature, 'topP': value.topP,
      'frequencyPenalty': value.frequencyPenalty, 'presencePenalty': value.presencePenalty,
      'maxTokens': value.maxTokens};
  }

  static SamplingParameters? readFrozen(Object? value) {
    if (value == null) return null;
    final overrides = read(value);
    if (overrides.fields.length != ChatSamplingField.values.length) throw const FormatException('Incomplete sampling');
    return overrides.apply(const SamplingParameters());
  }
}
