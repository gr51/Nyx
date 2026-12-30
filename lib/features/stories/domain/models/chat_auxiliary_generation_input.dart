// 保存辅助生成已冻结的路由、消息和采样参数，不依赖脚本协议或宿主传输。
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';

import 'chat_message.dart';

final class ChatAuxiliaryGenerationInput {
  ChatAuxiliaryGenerationInput({
    required this.revision,
    required ModelExecutionPlan plan,
    required List<ChatMessage> messages,
    this.sampling = const SamplingParameters(),
  }) : plan = ModelExecutionPlan(
         target: plan.target,
         strategy: plan.strategy,
         candidates: plan.candidates,
         groupVersion: plan.groupVersion,
         rotationIndex: plan.rotationIndex,
         timeout: plan.timeout,
       ),
       messages = List.unmodifiable(messages);

  final int revision;
  final ModelExecutionPlan plan;
  final List<ChatMessage> messages;
  final SamplingParameters sampling;

  @override
  String toString() => 'ChatAuxiliaryGenerationInput(<redacted>)';
}
