// 规划发送、重试与重新生成的资源，按显式开关保留已保存的用户消息并编排请求。
import 'dart:math';

import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/chat_resources/domain/models/prompt_generation_mode.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_character_filter.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';

import 'chat_resource_compiler.dart';

import 'package:nyx/features/chat_resources/domain/models/worldbook_scan_settings.dart';

import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_pattern.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rewriter.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_tokenizer.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_pin.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';

import '../models/chat_prompt_variables.dart';

/// What the resources in effect make of one turn.
final class ChatTurnPlan {
  ChatTurnPlan({
    required List<ChatMessage> messages,
    required this.userText,
    required List<ChatResourcePin> pins,
    this.preset,
    this.lore = const ActivatedLore.none(),
    this.timing = const WorldbookTimingState.empty(),
    Iterable<String> unappliedTokenBudgetBookIds = const [],
    List<RegexRule> rules = const [],
  }) : messages = List.unmodifiable(messages),
       pins = List.unmodifiable(pins),
       unappliedTokenBudgetBookIds = Set.unmodifiable(
         unappliedTokenBudgetBookIds,
       ),
       rules = List.unmodifiable(rules);

  /// A turn that uses no resources: [messages] go out as they are.
  ChatTurnPlan.plain(List<ChatMessage> messages)
    : this(
        messages: messages,
        userText: messages.lastOrNull?.role == ChatMessageRole.user
            ? messages.last.content
            : '',
        pins: const [],
      );

  /// The conversation as it is to be sent.
  final List<ChatMessage> messages;

  /// The user's message as it is to be kept.
  final String userText;

  /// Pins include disabled and unused request resources, never draft-only
  /// phrases.
  final List<ChatResourcePin> pins;
  final Preset? preset;

  /// Worldbook text as it is to be sent.
  final ActivatedLore lore;
  final WorldbookTimingState timing;

  /// 本候选缺少匹配分词器、未应用精确 token 预算的书籍 ID。
  final Set<String> unappliedTokenBudgetBookIds;

  /// The rules of this turn, for the reply once it arrives.
  final List<RegexRule> rules;
}

/// Brings the session's resources to bear on a turn, in SillyTavern's order:
/// rules that rewrite a message do so before it is kept, worldbooks read the
/// conversation as kept, and rules for the request alone touch only the
/// copies that are sent.
final class ChatTurnPlanner {
  const ChatTurnPlanner(this._matcher);

  /// Null where nothing can match safely; a turn that needs a rule to run
  /// then fails rather than go out unrewritten.
  final RegexMatcher? _matcher;

  RegexRewriter get _rewriter => RegexRewriter(_matcher ?? const _NoMatcher());

  /// [messages] are the conversation alone. They end in the user's message
  /// unless [hasCurrentUserMessage] is false. On a retry, [retryPins] fix the
  /// resources and the message is already as it was kept.
  /// Set [rewriteUserMessage] to false for regeneration with fresh resources
  /// and a saved user message. Omitting it keeps the legacy retry behavior.
  ///
  /// Throws [ChatResourceCompileException]; nothing is changed in part.
  Future<ChatTurnPlan> plan({
    required ResourceCatalogSnapshot catalog,
    required ChatResourceSelection selection,
    required List<ChatMessage> messages,
    List<ChatResourcePin>? retryPins,
    bool? rewriteUserMessage,
    bool hasCurrentUserMessage = true,
    bool handlesWorldbooks = false,
    bool handlesRegex = false,
    Future<List<String>> Function(
      List<({String text, String placement, int? depth})> texts,
      String stage,
    )?
    regexRewrite,
    MacroContext? macros,
    CharacterCard? character,
    ChatPromptVariables? promptVariables,
    Random? random,
    WorldbookTimingState timing = const WorldbookTimingState.empty(),
    int? messageCount,
    WorldbookScanSettings worldbookSettings = const WorldbookScanSettings(),
    PromptGenerationMode generationMode = PromptGenerationMode.normal,
    WorldbookTokenizer? tokenizer,
  }) async {
    // 在改写前核验当前输入，避免把非用户尾消息改写后伪装成用户消息。
    if (hasCurrentUserMessage &&
        (messages.isEmpty || messages.last.role != ChatMessageRole.user)) {
      throw const ChatResourceCompileException(
        ChatResourceCompileFailureKind.invalid,
        'Messages must end in the current user prompt',
      );
    }
    const compiler = ChatResourceCompiler();
    final resources = compiler.resolve(
      catalog: catalog,
      selection: selection,
      characterId: character?.id,
      retryPins: retryPins,
    );
    final rules = ChatResourceCompiler.rulesOf(resources);
    final worldbookCharacter = character == null
        ? null
        : _worldbookCharacter(character);
    try {
      var kept = messages;
      if (hasCurrentUserMessage &&
          (rewriteUserMessage ?? retryPins == null) &&
          messages.isNotEmpty) {
        final written = messages.last.content;
        final plugin = handlesRegex && regexRewrite != null
            ? await _pluginRewrite(
                regexRewrite,
                [(text: written, placement: 'userInput', depth: 0)],
                'message',
              )
            : null;
        final rewritten = plugin != null
            ? plugin.first
            : await _rewriter.rewriteOne(
                written,
                rules,
                stage: RegexStage.message,
                placement: RegexPlacement.userInput,
                depth: 0,
                macros: macros,
              );
        // A message rewritten to nothing would leave nothing to answer.
        if (rewritten != written && rewritten.trim().isNotEmpty) {
          kept = [
            ...messages.take(messages.length - 1),
            ChatMessage(
              role: ChatMessageRole.user,
              content: rewritten,
              images: messages.last.images,
              sourceMessageId: messages.last.sourceMessageId,
            ),
          ];
        }
      }
      final compiled = await compiler.compileAsync(
        resources: resources,
        messages: kept,
        macros: macros,
        character: worldbookCharacter,
        promptVariables: promptVariables,
        random: random,
        timing: timing,
        worldbookSettings: worldbookSettings,
        generationMode: generationMode,
        tokenizer: tokenizer,
        hasCurrentUserMessage: hasCurrentUserMessage,
        handlesWorldbooks: handlesWorldbooks,
        regexMatcher: _matcher,
        messageCount: messageCount,
      );
      final lore = compiled.lore;
      final promptTexts =
          <({String text, RegexPlacement placement, int? depth})>[
          for (final (index, message) in kept.indexed)
            (
              text: message.content,
              placement: message.role == ChatMessageRole.user
                  ? RegexPlacement.userInput
                  : RegexPlacement.aiOutput,
              depth: kept.length - index - 1,
            ),
          for (final text in [
            ...lore.before,
            ...lore.after,
            ...lore.examplesTop,
            ...lore.examplesBottom,
            ...lore.beforeAuthorNote,
            ...lore.afterAuthorNote,
            ...lore.outlets.values.expand((texts) => texts),
          ])
            (text: text, placement: RegexPlacement.worldInfo, depth: null),
          for (final block in lore.atDepth)
            (
              text: block.text,
              placement: RegexPlacement.worldInfo,
              depth: block.depth,
            ),
      ];
      final plugin = handlesRegex && regexRewrite != null
          ? await _pluginRewrite(
              regexRewrite,
              [
                for (final item in promptTexts)
                  (
                    text: item.text,
                    placement: item.placement.name,
                    depth: item.depth,
                  ),
              ],
              'prompt',
            )
          : null;
      final sent =
          plugin ??
          await _rewriter.rewrite(
            promptTexts,
            rules,
            stage: RegexStage.prompt,
            macros: macros,
          );
      // The same order they were handed over in.
      var next = kept.length;
      List<String> take(int count) => sent.sublist(next, next += count);
      List<String> present(List<String> texts) => [
        for (final text in texts)
          if (text.trim().isNotEmpty) text,
      ];
      final before = take(lore.before.length);
      final after = take(lore.after.length);
      final examplesTop = take(lore.examplesTop.length);
      final examplesBottom = take(lore.examplesBottom.length);
      final beforeAuthorNote = take(lore.beforeAuthorNote.length);
      final afterAuthorNote = take(lore.afterAuthorNote.length);
      final outlets = {
        for (final outlet in lore.outlets.entries)
          outlet.key: present(take(outlet.value.length)),
      };
      final atDepth = take(lore.atDepth.length);
      return ChatTurnPlan(
        messages: [
          for (final (index, message) in kept.indexed)
            ChatMessage(
              role: message.role,
              content: sent[index],
              images: message.images,
              sourceMessageId: message.sourceMessageId,
            ),
        ],
        userText: hasCurrentUserMessage ? kept.last.content : '',
        pins: compiled.pins,
        timing: compiled.timing,
        unappliedTokenBudgetBookIds: compiled.unappliedTokenBudgetBookIds,
        preset: compiled.preset,
        lore: ActivatedLore(
          before: present(before),
          after: present(after),
          examplesTop: present(examplesTop),
          examplesBottom: present(examplesBottom),
          beforeAuthorNote: present(beforeAuthorNote),
          afterAuthorNote: present(afterAuthorNote),
          outlets: outlets,
          atDepth: [
            for (final (index, block) in lore.atDepth.indexed)
              if (atDepth[index].trim().isNotEmpty)
                (depth: block.depth, role: block.role, text: atDepth[index]),
          ],
        ),
        rules: rules,
      );
    } on RegexFailure catch (failure) {
      throw ChatResourceCompileException(
        failure.kind == RegexFailureKind.invalid
            ? ChatResourceCompileFailureKind.invalid
            : ChatResourceCompileFailureKind.limit,
        failure.ruleId == null
            ? 'Worldbook keyword matching could not complete'
            : 'A replacement rule could not be applied',
        resourceKind: failure.ruleId == null
            ? ResourceKind.worldbook
            : ResourceKind.regex,
        resourceId: failure.ruleId,
      );
    }
  }

  /// 失败由生成 owner 标记为资源处理失败并保留已接收正文，不伪装成改写成功。
  /// 合法规则仅得到空白时仍保留正文，避免删除完整回复。
  Future<String> reply(
    String text,
    List<RegexRule> rules, {
    MacroContext? macros,
    bool handlesRegex = false,
    Future<List<String>> Function(
      List<({String text, String placement, int? depth})> texts,
      String stage,
    )?
    regexRewrite,
  }) async {
    if (handlesRegex && regexRewrite != null) {
      final plugin = await _pluginRewrite(
        regexRewrite,
        [(text: text, placement: 'aiOutput', depth: 0)],
        'reply',
      );
      if (plugin != null && plugin.first.trim().isNotEmpty) return plugin.first;
    }
    try {
      final rewritten = await _rewriter.rewriteOne(
        text,
        rules,
        stage: RegexStage.message,
        placement: RegexPlacement.aiOutput,
        depth: 0,
        macros: macros,
      );
      return rewritten.trim().isEmpty ? text : rewritten;
    } on RegexFailure {
      throw const ChatFailure(
        ChatFailureKind.resourceProcessing,
        phase: ChatFailurePhase.responseAccepted,
      );
    }
  }
}

final _pathSeparators = RegExp(r'[/\\]');
final _filenameExtension = RegExp(r'\.[^.]+$');

WorldbookCharacterContext _worldbookCharacter(CharacterCard card) {
  final filename = card.portraitPath?.split(_pathSeparators).last;
  // 导入后统一使用的本地头像文件名不是原角色标识。
  final portrait =
      filename == null ||
          (card.isLibraryManaged && filename.toLowerCase() == 'portrait.png')
      ? null
      : filename.replaceFirst(_filenameExtension, '');
  return WorldbookCharacterContext(
    name: card.name,
    aliases: [card.id, ?portrait],
    tags: card.tags,
  );
}

final class _NoMatcher implements RegexMatcher {
  const _NoMatcher();

  @override
  Future<List<List<RegexHit>>> find(RegexPattern pattern, List<String> texts) =>
      throw const RegexFailure(RegexFailureKind.timeout);
}

/// 插件改写失败或长度不一致时回退宿主正则，不中断请求。
Future<List<String>?> _pluginRewrite(
  Future<List<String>> Function(
    List<({String text, String placement, int? depth})> texts,
    String stage,
  )
  rewrite,
  List<({String text, String placement, int? depth})> texts,
  String stage,
) async {
  try {
    final result = await rewrite(texts, stage);
    return result.length == texts.length ? result : null;
  } on Object {
    return null;
  }
}
