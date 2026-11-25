// 提供编辑测试共用的合成会话，保留路由、资源出处、失败与草稿字段。
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_pin.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_routing.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

const editCharacter = CharacterCard(
  id: 'edit-character',
  name: 'Synthetic',
  description: 'Synthetic context',
  tags: [],
  openingMessage: 'Hello {{char}}',
);

ChatSessionSnapshot messageEditSnapshot({
  String id = 'session-edit',
  ChatTurnStatus status = ChatTurnStatus.complete,
  bool restored = false,
  List<String> ruleIds = const [],
  ChatAppearanceLayout? layout,
  ChatAppearanceMode? mode,
}) {
  const reference = ModelReference(providerId: 'provider', modelId: 'model');
  final failed = status == ChatTurnStatus.failed;
  return ChatSessionSnapshot(
    id: id,
    character: editCharacter,
    opening: editCharacter.openingMessage,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    revision: 1,
    draft: restored ? 'original user' : 'unfinished draft',
    restoredTurnId: restored ? 'turn-edit' : null,
    failure: failed ? ChatFailureKind.timeout : null,
    appearanceOverrides: layout == null && mode == null
        ? null
        : ChatAppearanceOverrides(layout: layout, mode: mode),
    resources: ChatResourceSelection(regexRuleIds: ruleIds),
    turns: [
      ChatTurn(
        id: 'turn-edit',
        userText: 'original user',
        assistantText: 'original reply',
        status: status,
        failure: failed ? ChatFailureKind.timeout : null,
        routing: ChatTurnRouting(
          target: const DirectModelTarget(reference),
          strategy: ModelRoutingStrategy.manual,
          attempts: [
            ChatRouteAttempt(
              reference: reference,
              result: failed
                  ? ChatRouteResult.failed
                  : ChatRouteResult.complete,
              failure: failed
                  ? const ChatFailure(ChatFailureKind.timeout)
                  : null,
            ),
          ],
        ),
        resourcePins: const [
          ChatResourcePin(
            kind: ResourceKind.regex,
            id: 'historical',
            revision: 3,
          ),
        ],
      ),
    ],
  );
}
