// 为待持久化回合分配有界轮询位置，同目标同定义的显式重试复用原位置。
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/services/model_route_planner.dart';

import '../models/chat_routing.dart';
import 'chat_worldbook_tokenizer_provider.dart';

final class ChatRouteAllocation {
  const ChatRouteAllocation(this.plan, this.cursors);
  final ModelExecutionPlan plan;
  final List<ChatRoutingCursor> cursors;

  static ChatRouteAllocation? prepare({
    required ModelConfiguration configuration,
    required List<ChatRoutingCursor> cursors,
    ChatTurnRouting? retry,
    ChatWorldbookTokenizerProvider? tokenizerProvider,
  }) {
    final target = configuration.currentTarget;
    final group = target is RoutingModelTarget
        ? configuration.group(target.groupId)
        : null;
    final retained = <ChatRoutingCursor>[
      for (final cursor in cursors)
        if (configuration.group(cursor.groupId) case final group?)
          if (group.strategy == ModelRoutingStrategy.roundRobin &&
              group.version == cursor.groupVersion)
            cursor,
    ];
    var index = 0;
    final reuse =
        group != null &&
        group.strategy == ModelRoutingStrategy.roundRobin &&
        retry?.target == target &&
        retry?.strategy == group.strategy &&
        retry?.groupVersion == group.version &&
        retry?.rotationIndex != null;
    if (reuse) {
      index = retry!.rotationIndex!;
    } else if (group != null) {
      for (final cursor in retained) {
        if (cursor.groupId == group.id) index = cursor.nextIndex;
      }
    }
    if (group != null && group.members.isNotEmpty) {
      index %= group.members.length;
    }
    final plan = ModelRoutePlanner.resolve(
      configuration,
      rotationIndex: index,
      worldbookTokenizers:
          (tokenizerProvider ?? ChatWorldbookTokenizerProviders.current)
              .forConfiguration(configuration),
    );
    if (plan == null) return null;
    if (group != null &&
        plan.strategy == ModelRoutingStrategy.roundRobin &&
        !reuse) {
      retained.removeWhere((cursor) => cursor.groupId == group.id);
      retained.add(
        ChatRoutingCursor(
          groupId: group.id,
          groupVersion: group.version,
          nextIndex: (index + 1) % group.members.length,
        ),
      );
    }
    return ChatRouteAllocation(plan, List.unmodifiable(retained));
  }
}
