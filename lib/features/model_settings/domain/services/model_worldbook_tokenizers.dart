// 将真实本地分词器绑定到完整模型连接快照，未注册或匹配歧义时明确返回未支持。
import 'package:nyx/features/chat_resources/domain/services/worldbook_tokenizer.dart';

import '../models/model_connection.dart';
import '../models/model_connection_validation.dart';
import '../models/model_reference.dart';

enum ModelWorldbookTokenizerFailureKind { unavailable, invalidCount }

/// 分词失败只暴露固定原因，不携带模型凭据、原文或底层异常。
final class ModelWorldbookTokenizerFailure implements Exception {
  const ModelWorldbookTokenizerFailure(this.kind);

  final ModelWorldbookTokenizerFailureKind kind;

  @override
  String toString() => 'ModelWorldbookTokenizerFailure(${kind.name})';
}

/// 由可信宿主在加载并确认真实词表、算法与模型对应后创建；不从模型名猜测。
/// [tokenizerId] 应标识确定的算法及词表版本；本对象和引擎均不写入模型配置。
final class ModelWorldbookTokenizerBinding implements WorldbookTokenizer {
  factory ModelWorldbookTokenizerBinding({
    required ModelReference reference,
    required ModelConnection connection,
    required String tokenizerId,
    required WorldbookTokenizer tokenizer,
  }) {
    final snapshot = ModelConnectionValidation.normalize(connection);
    if (snapshot.modelId != reference.modelId ||
        tokenizerId.isEmpty ||
        tokenizerId.length > 256 ||
        RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(tokenizerId)) {
      throw ArgumentError('Invalid model tokenizer binding');
    }
    return ModelWorldbookTokenizerBinding._(
      reference,
      snapshot,
      tokenizerId,
      tokenizer,
    );
  }

  const ModelWorldbookTokenizerBinding._(
    this.reference,
    this._connection,
    this.tokenizerId,
    this._tokenizer,
  );

  final ModelReference reference;
  final String tokenizerId;
  final ModelConnection _connection;
  final WorldbookTokenizer _tokenizer;

  /// 供应商身份、完整模型 ID、协议、端点和请求配置必须与实际候选一致。
  /// 凭据或路由请求参数变化后，旧绑定不得继续声明该连接支持精确计量。
  bool matches(ModelReference reference, ModelConnection connection) {
    if (this.reference != reference) return false;
    try {
      final actual = ModelConnectionValidation.normalize(connection);
      return _connection.baseUrl == actual.baseUrl &&
          _connection.modelId == actual.modelId &&
          _connection.protocol == actual.protocol &&
          _connection.apiKey == actual.apiKey &&
          _connection.reasoningEffort == actual.reasoningEffort &&
          _connection.thinkingMode == actual.thinkingMode &&
          _sameJson(_connection.headers, actual.headers) &&
          _sameJson(_connection.extraBody, actual.extraBody);
    } catch (_) {
      return false;
    }
  }

  /// 完整原文直接交给真实引擎，保留分隔符，不增加角色、模板或特殊词元。
  /// 引擎应保持本地、同步及确定性；失败不回退到字符数、估算或远端请求。
  @override
  int countTokens(String text) {
    final int count;
    try {
      count = _tokenizer.countTokens(text);
    } catch (_) {
      throw const ModelWorldbookTokenizerFailure(
        ModelWorldbookTokenizerFailureKind.unavailable,
      );
    }
    if (count < 0) {
      throw const ModelWorldbookTokenizerFailure(
        ModelWorldbookTokenizerFailureKind.invalidCount,
      );
    }
    return count;
  }

  @override
  String toString() => 'ModelWorldbookTokenizerBinding(<redacted>)';
}

/// 只包含宿主明确安装的精确实现，不根据供应商、模型前缀或协议选择近似分词器。
final class ModelWorldbookTokenizers {
  ModelWorldbookTokenizers(Iterable<ModelWorldbookTokenizerBinding> bindings)
    : _bindings = List.unmodifiable(bindings);

  /// 当前没有随应用提供真实分词引擎或词表；默认所有模型均明确未支持。
  const ModelWorldbookTokenizers.unsupported() : _bindings = const [];

  final List<ModelWorldbookTokenizerBinding> _bindings;

  /// null 表示本次连接未支持精确 token budget；调用方保留未应用预算诊断。
  /// 同一实际连接匹配多个实现也视为未支持，避免按注册顺序选择不同词表。
  ModelWorldbookTokenizerBinding? resolve({
    required ModelReference reference,
    required ModelConnection connection,
  }) {
    ModelWorldbookTokenizerBinding? found;
    for (final binding in _bindings) {
      if (!binding.matches(reference, connection)) continue;
      if (found != null) return null;
      found = binding;
    }
    return found;
  }

  @override
  String toString() => 'ModelWorldbookTokenizers(<redacted>)';
}

bool _sameJson(Object? left, Object? right) {
  if (left is Map<String, Object?> && right is Map<String, Object?>) {
    if (left.length != right.length) return false;
    for (final key in left.keys) {
      if (!right.containsKey(key) || !_sameJson(left[key], right[key])) {
        return false;
      }
    }
    return true;
  }
  if (left is List<Object?> && right is List<Object?>) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (!_sameJson(left[index], right[index])) return false;
    }
    return true;
  }
  // JSON 数值的整数、小数及有符号零保留各自的请求表示。
  if (left is num && right is num) {
    return left.toString() == right.toString();
  }
  return left == right;
}
