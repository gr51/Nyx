// 用稀疏键区分继承、指定值与显式省略，并生成冻结采样值。
import 'package:nyx/domain/models/sampling_parameters.dart';

enum ChatSamplingField { temperature, topP, frequencyPenalty, presencePenalty, maxTokens }

final class ChatSamplingOverrides {
  const ChatSamplingOverrides.empty() : fields = const {};
  ChatSamplingOverrides(Map<ChatSamplingField, num?> values) : fields = Map.unmodifiable(values);
  final Map<ChatSamplingField, num?> fields;

  SamplingParameters apply(SamplingParameters base) {
    num? get(ChatSamplingField field, num? fallback) => fields.containsKey(field) ? fields[field] : fallback;
    final tokens = get(ChatSamplingField.maxTokens, base.maxTokens);
    return SamplingParameters(
      temperature: get(ChatSamplingField.temperature, base.temperature)?.toDouble(),
      topP: get(ChatSamplingField.topP, base.topP)?.toDouble(),
      frequencyPenalty: get(ChatSamplingField.frequencyPenalty, base.frequencyPenalty)?.toDouble(),
      presencePenalty: get(ChatSamplingField.presencePenalty, base.presencePenalty)?.toDouble(),
      maxTokens: tokens is int ? tokens : null,
      omitMaxTokens: tokens == null,
    );
  }

  bool get valid => (fields[ChatSamplingField.maxTokens] == null ||
      fields[ChatSamplingField.maxTokens] is int) && apply(const SamplingParameters()).isValid;

  @override
  bool operator ==(Object other) => other is ChatSamplingOverrides &&
      other.fields.length == fields.length && fields.entries.every((entry) =>
        other.fields.containsKey(entry.key) && other.fields[entry.key] == entry.value);
  @override
  int get hashCode => Object.hashAllUnordered(fields.entries.map((e) => Object.hash(e.key, e.value)));
}
