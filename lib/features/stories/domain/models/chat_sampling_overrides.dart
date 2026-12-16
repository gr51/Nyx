// 用稀疏键区分继承、指定值与显式省略，并生成冻结采样值。
import 'package:nyx/domain/models/sampling_parameters.dart';

enum ChatSamplingField {
  temperature,
  topP,
  frequencyPenalty,
  presencePenalty,
  maxTokens,
  topK,
  minP,
  repetitionPenalty,
  stop,
  seed;

  /// 旧版本就有的字段；冻结采样必须包含它们，新增字段缺失时视为未设置。
  static const legacy = {temperature, topP, frequencyPenalty, presencePenalty, maxTokens};

  bool get isInteger => this == maxTokens || this == topK || this == seed;
}

final class ChatSamplingOverrides {
  const ChatSamplingOverrides.empty() : fields = const {};

  /// 数值字段的值为 num，[ChatSamplingField.stop] 的值为字符串列表，null 表示不发送。
  ChatSamplingOverrides(Map<ChatSamplingField, Object?> values)
    : fields = Map.unmodifiable({
        for (final MapEntry(:key, :value) in values.entries)
          key: value is List ? List<Object?>.unmodifiable(value) : value,
      });
  final Map<ChatSamplingField, Object?> fields;

  SamplingParameters apply(SamplingParameters base) {
    Object? get(ChatSamplingField field, Object? fallback) =>
        fields.containsKey(field) ? fields[field] : fallback;
    double? real(ChatSamplingField field, double? fallback) =>
        switch (get(field, fallback)) { num value => value.toDouble(), _ => null };
    int? integer(ChatSamplingField field, int? fallback) =>
        switch (get(field, fallback)) { int value => value, _ => null };
    final tokens = get(ChatSamplingField.maxTokens, base.maxTokens);
    final stop = get(ChatSamplingField.stop, base.stop);
    return SamplingParameters(
      temperature: real(ChatSamplingField.temperature, base.temperature),
      topP: real(ChatSamplingField.topP, base.topP),
      frequencyPenalty: real(ChatSamplingField.frequencyPenalty, base.frequencyPenalty),
      presencePenalty: real(ChatSamplingField.presencePenalty, base.presencePenalty),
      maxTokens: tokens is int ? tokens : null,
      omitMaxTokens: tokens == null,
      topK: integer(ChatSamplingField.topK, base.topK),
      minP: real(ChatSamplingField.minP, base.minP),
      repetitionPenalty: real(ChatSamplingField.repetitionPenalty, base.repetitionPenalty),
      stop: stop is List && stop.isNotEmpty ? List<String>.unmodifiable(stop.cast<String>()) : null,
      seed: integer(ChatSamplingField.seed, base.seed),
    );
  }

  bool get valid {
    for (final MapEntry(:key, :value) in fields.entries) {
      if (value == null) continue;
      final ok = switch (key) {
        ChatSamplingField.stop => value is List && value.every((item) => item is String),
        _ when key.isInteger => value is int,
        _ => value is num,
      };
      if (!ok) return false;
    }
    return apply(const SamplingParameters()).isValid;
  }

  static bool _same(Object? a, Object? b) {
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    }
    return a == b;
  }

  @override
  bool operator ==(Object other) => other is ChatSamplingOverrides &&
      other.fields.length == fields.length && fields.entries.every((entry) =>
        other.fields.containsKey(entry.key) && _same(other.fields[entry.key], entry.value));
  @override
  int get hashCode => Object.hashAllUnordered(fields.entries.map((e) =>
      Object.hash(e.key, e.value is List ? Object.hashAll(e.value as List) : e.value)));
}
