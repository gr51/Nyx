// 在新会话发布前一次处理全部开场正文规则，持久化候选及来源且不改写角色卡。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rewriter.dart';

import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/services/chat_opening_origin.dart';

/// Only a detached newly created session may be supplied. There is deliberately
/// no load/reopen path: saved candidate text is never run through message rules
/// a second time, and changing a candidate preserves its own variables/info.
Future<void> prepareChatOpening({
  required ChatSession session,
  required List<RegexRule> rules,
  required RegexMatcher? matcher,
}) async {
  final applicable = rules
      .where(
        (rule) =>
            rule.enabled &&
            regexRuleApplies(
              rule,
              stage: RegexStage.message,
              placement: RegexPlacement.aiOutput,
            ),
      )
      .toList();
  if (applicable.isNotEmpty && matcher == null) {
    throw const RegexFailure(RegexFailureKind.timeout);
  }
  final stream = session.messageStream;
  final opening = stream.opening;
  if (session.turns.isNotEmpty ||
      session.savedRevision != 0 ||
      opening == null ||
      opening.swipes.length != 1 ||
      stream.chatMetadata.containsKey(ChatOpeningOrigin.metadataKey)) {
    throw StateError('Opening preparation requires a new session');
  }
  final origin = ChatOpeningOrigin.create(session.character, opening.id);
  final rewritten = <String>[];
  for (final text in session.openingChoices) {
    final next = applicable.isEmpty
        ? text
        : await RegexRewriter(matcher!).rewriteOne(
            text,
            applicable,
            stage: RegexStage.message,
            placement: RegexPlacement.aiOutput,
            macros: session.macros.withValues({MacroValue.greeting: text}),
          );
    if (next.length > ChatMessageLimits.opening || next.contains('\u0000')) {
      throw const RegexFailure(RegexFailureKind.tooLarge);
    }
    rewritten.add(next);
  }
  final record = ChatMessageRecord(
    id: opening.id,
    role: opening.role,
    name: opening.name,
    hidden: opening.hidden,
    mes: rewritten.first,
    createdAt: opening.createdAt,
    swipes: rewritten,
    variables: opening.variables,
    swipeInfo: opening.swipeInfo,
    extra: opening.extra,
  );
  session.replaceMessageStream(
    stream.copyWith(
      messages: [
        for (final item in stream.messages)
          item.id == record.id ? record : item,
      ],
      chatMetadata: {
        ...stream.chatMetadata,
        ChatOpeningOrigin.metadataKey: origin,
      },
    ),
  );
}
