// 冻结一次发送的连接候选及匹配的精确世界书分词器，避免后续配置改动重定向请求。
import 'package:nyx/features/chat_resources/domain/services/worldbook_tokenizer.dart';

import '../services/model_worldbook_tokenizers.dart';
import 'model_connection.dart';
import 'model_connection_validation.dart';
import 'model_reference.dart';
import 'model_routing_group.dart';
import 'model_target.dart';

final class ModelExecutionCandidate {
  const ModelExecutionCandidate({
    required this.reference,
    required this.connection,
    this.tokenizerBinding,
  });
  final ModelReference reference;
  final ModelConnection connection;

  /// 仅属于该候选的运行期绑定，不进入配置、会话持久化或脚本协议。
  final ModelWorldbookTokenizerBinding? tokenizerBinding;

  /// null 明确表示该实际连接未支持精确世界书 token budget。
  /// 手动构造或复制候选也必须重新匹配完整连接，禁止复用其他模型的计数器。
  WorldbookTokenizer? get worldbookTokenizer {
    final binding = tokenizerBinding;
    return binding != null && binding.matches(reference, connection)
        ? binding
        : null;
  }

  @override
  String toString() => 'ModelExecutionCandidate(<redacted>)';
}

final class ModelExecutionPlan {
  ModelExecutionPlan({
    required this.target,
    required this.strategy,
    required List<ModelExecutionCandidate> candidates,
    this.groupVersion,
    this.rotationIndex,
    this.timeout = const Duration(minutes: 30),
  }) : candidates = List.unmodifiable([
         for (final candidate in candidates)
           ModelExecutionCandidate(
             reference: candidate.reference,
             connection: ModelConnectionValidation.normalize(
               candidate.connection,
             ),
             tokenizerBinding: candidate.tokenizerBinding,
           ),
       ]);
  final ModelTarget target;
  final ModelRoutingStrategy strategy;
  final List<ModelExecutionCandidate> candidates;
  final int? groupVersion;
  final int? rotationIndex;

  /// Hard limit across every candidate. This must exceed the transport
  /// total timeout so the transport can report its more specific timeout first.
  final Duration timeout;

  @override
  String toString() => 'ModelExecutionPlan(<redacted>)';
}
