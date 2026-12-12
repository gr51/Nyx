// 按版本映射完整会话文档与冻结角色数据，隔离序列化、结构校验和中断恢复。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_depth_prompt.dart';
import 'package:nyx/features/library/domain/models/character_expression.dart';
import 'package:nyx/features/library/data/services/character_offline_assets.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_image_attachment.dart';
import '../../domain/models/chat_group.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_message_stream.dart';
import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_reply.dart';
import '../../domain/models/chat_resource_selection.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_session_failure.dart';
import '../../domain/models/chat_session_note.dart';
import '../../../plugins/domain/models/plugin_session_policy.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_turn.dart';
import 'chat_appearance_mapper.dart';
import 'chat_auto_summary_mapper.dart';
import 'chat_compaction_mapper.dart';
import '../../domain/models/chat_auto_summary.dart';
import '../../domain/models/chat_compaction.dart';
import 'chat_routing_mapper.dart';
import 'chat_plugin_grant_mapper.dart';
import 'chat_session_note_mapper.dart';
import 'chat_story_script_mapper.dart';
import '../../domain/models/chat_story_script.dart';
import 'chat_sampling_mapper.dart';
import '../../domain/models/chat_sampling_overrides.dart';
import 'chat_character_overrides_mapper.dart';
import '../../domain/models/chat_character_overrides.dart';
import 'chat_resource_mapper.dart';
import 'chat_session_target_mapper.dart';
import 'chat_session_recovery.dart';
import 'chat_worldbook_timing_mapper.dart';
import 'chat_worldbook_settings_mapper.dart';
import '../../domain/models/chat_worldbook_settings.dart';

part 'chat_message_stream_mapper.dart';
part 'chat_session_v16_migration.dart';

abstract final class ChatSessionMapper {
  static final safeId = RegExp(r'^session-[a-z0-9-]{1,96}$');
  static final _turnId = RegExp(r'^turn-[a-z0-9-]{1,128}$');
  static final _personaId = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,95}$');
  // v16: 回复候选；v17: 消息流投影；v18: 显式角色卡运行协议；v19: 独立助手回合。
  // v20: 消息候选稳定身份；v21: 会话级插件生成策略；v22: 会话世界书扩展设置。
  static const currentVersion = 22;
  // 已接受的角色内容原样随会话持久化，不再套用导入前的产品容量配额。
  static const int? maxFileBytes = null;
  static const maxTurns = 1024;
  static const maxRevision = 0x1fffffffffffff;
  static const int? maxCharacterText = null;
  static const maxUserText = ChatMessageLimits.user;
  static const maxAssistantText = ChatMessageLimits.assistant;
  static const _rootKeys = {
    'version',
    'id',
    'revision',
    'createdAt',
    'updatedAt',
    'character',
    'draft',
    'restoredTurnId',
    'failure',
  };
  static const _characterKeys = {
    'id',
    'name',
    'description',
    'personality',
    'scenario',
    'tags',
    'openingMessage',
    'format',
    'hasLorebook',
  };
  static const _promptCharacterKeys = {
    'systemPrompt',
    'postHistoryInstructions',
    'messageExample',
    'alternateGreetings',
    'depthPrompt',
  };
  static const _turnKeys = {
    'id',
    'userText',
    'assistantText',
    'status',
    'failure',
  };

  static bool isSafeId(String id) => safeId.stringMatch(id) == id;

  static Map<String, Object?> encode(ChatSessionSnapshot value) {
    try {
      return _document(value);
    } on FormatException {
      _invalid();
    }
  }

  static Uint8List encodeBytes(ChatSessionSnapshot value) {
    try {
      return _bytes(_document(value));
    } on FormatException {
      _invalid();
    }
  }

  static Map<String, Object?> _document(ChatSessionSnapshot value) {
    if (!isSafeId(value.id)) {
      _invalid();
    }
    if (value.turns.length > maxTurns) {
      _tooLarge();
    }
    final document = <String, Object?>{
      'version': currentVersion,
      'worldbookSettings': ChatWorldbookSettingsMapper.encode(
        value.worldbookSettings,
      ),
      'worldbookTiming': ChatWorldbookTimingMapper.encode(
        value.worldbookTiming,
      ),
      'personaId': value.personaId,
      'resources': ChatResourceMapper.selection(value.resources),
      'pluginGrants': ChatPluginGrantMapper.encode(value.pluginGrants),
      'pluginGenerationMode': value.pluginGenerationMode.storageValue,
      'modelTarget': ChatSessionTargetMapper.encode(value.modelTarget),
      'appearance': ChatAppearanceMapper.encode(value.appearanceOverrides),
      'id': value.id,
      'revision': value.revision,
      'customTitle': value.customTitle,
      'sessionNote': ChatSessionNoteMapper.encode(value.sessionNote),
      // 剧情剧本默认为空时省略字段，旧文档按未配置读取。
      ChatStoryScriptMapper.key: ?ChatStoryScriptMapper.encode(
        value.storyScript,
      ),
      'characterOverrides': ChatCharacterOverridesMapper.encode(
        value.characterOverrides,
      ),
      'samplingOverrides': ChatSamplingMapper.write(value.samplingOverrides),
      // 默认关闭时省略字段，旧文档按关闭读取。
      ChatAutoSummaryMapper.key: ?ChatAutoSummaryMapper.encode(
        value.autoSummary,
      ),
      // 未压缩时省略字段，旧文档按未压缩读取。
      ChatCompactionMapper.key: ?ChatCompactionMapper.encode(
        value.compaction,
      ),
      'createdAt': value.createdAt.toUtc().toIso8601String(),
      'updatedAt': value.updatedAt.toUtc().toIso8601String(),
      // 群聊标记：存在 group 键即群聊；单角色会话不写入，旧存档按单角色读取。
      if (value.group case final group?) 'group': _groupDocument(group),
      'character': _characterDocument(value.character),
      // The rendered greeting and the original character template are distinct.
      'draft': value.draft,
      'restoredTurnId': value.restoredTurnId,
      'failure': value.failure?.name,
      'routingCursors': ChatRoutingMapper.cursors(value.routingCursors),
      ..._StreamMapper.write(value.messageStream),
    };
    _snapshot(document, fileId: value.id);
    return document;
  }

  static Uint8List _bytes(Map<String, Object?> document) =>
      Uint8List.fromList(JsonUtf8Encoder().convert(document));

  /// Disabling recovery is only for comparing a committed revision on save.
  static ChatSessionSnapshot decode(
    List<int> bytes, {
    required String fileId,
    bool recoverInterrupted = true,
  }) {
    try {
      final snapshot = _snapshot(
        jsonDecode(utf8.decode(bytes, allowMalformed: false)),
        fileId: fileId,
      );
      return recoverInterrupted ? recoverChatSession(snapshot) : snapshot;
    } on ChatSessionFailure {
      rethrow;
    } on FormatException {
      _invalid();
    }
  }

  static ChatSessionSnapshot _snapshot(
    Object? value, {
    required String fileId,
  }) {
    if (value is! Map<String, Object?>) {
      _invalid();
    }
    final version = value['version'];
    if (version is! int || version < 1 || version > currentVersion) {
      _invalid();
    }
    final root = _object(value, {
      ..._rootKeys,
      if (version < 17) ...{'turns', 'opening'},
      if (version >= 17) ...{
        'messages',
        'turnLinks',
        'openingMessageId',
        'chatMetadata',
        'characterVariables',
      },
      if (version >= 2) 'routingCursors',
      if (version >= 3) ...{'modelTarget', 'appearance'},
      if (version >= 4) 'resources',
      if (version >= 5) 'pluginGrants',
      if (version >= 7) 'personaId',
      if (version >= 9) 'worldbookTiming',
      if (version >= 10) 'openingVisibility',
      if (version >= 11) 'worldbookSettings',
      if (version >= 12) 'customTitle',
      if (version >= 13) 'sessionNote',
      if (version >= 14) 'characterOverrides',
      if (version >= 15) 'samplingOverrides',
      // 策略缺省沿用逐次确认；其余根字段仍按版本严格校验。
      if (version >= 21 && value.containsKey('pluginGenerationMode'))
        'pluginGenerationMode',
      // 自动摘要默认关闭时不写入，旧文档与新文档共用同一版本号。
      if (version >= 21 && value.containsKey(ChatAutoSummaryMapper.key))
        ChatAutoSummaryMapper.key,
      // 群聊与自动摘要一样按需写入；缺少该键的旧文档仍是单角色会话。
      if (version >= 21 && value.containsKey('group')) 'group',
      // 剧情剧本按需写入；缺少该键的旧文档按空剧本读取。
      if (version >= 22 && value.containsKey(ChatStoryScriptMapper.key))
        ChatStoryScriptMapper.key,
      // 上下文压缩快照按需写入；缺少该键的旧文档按未压缩读取。
      if (version >= 22 && value.containsKey(ChatCompactionMapper.key))
        ChatCompactionMapper.key,
    });
    if (root['id'] != fileId || !isSafeId(fileId)) {
      _invalid();
    }
    final revision = root['revision'];
    if (revision is! int || revision < 1 || revision > maxRevision) {
      _invalid();
    }
    final created = _date(root, 'createdAt');
    final updated = _date(root, 'updatedAt');
    if (updated.isBefore(created)) {
      _invalid();
    }
    final character = _character(root['character'], version);
    final group = _group(root['group']);
    final personaId = root['personaId'];
    if (personaId != null &&
        (personaId is! String ||
            _personaId.stringMatch(personaId) != personaId)) {
      _invalid();
    }
    final stream = version >= 17
        ? _StreamMapper.read(
            root,
            allowAssistantOnly: version >= 19,
            stableCandidateIds: version >= 20,
          )
        : null;
    final v16 = version == 16 ? _V16Migration.read(root, character.name) : null;
    final entries = version < 16 ? root['turns'] : const <Object?>[];
    if (entries is! List) {
      _invalid();
    }
    if (entries.length > maxTurns) {
      _tooLarge();
    }
    final ids = <String>{};
    final legacyTurns = [
      for (final value in entries) _legacyTurn(value, version, ids),
    ];
    final turns = <ChatTurn>[
      ...?stream?.projectTurns(),
      ...?v16?.projectTurns(),
      ...legacyTurns,
    ];
    if (turns
        .take(turns.length - (turns.isEmpty ? 0 : 1))
        .any((turn) => turn.status == ChatTurnStatus.generating)) {
      _invalid();
    }
    final draft = _text(root, 'draft', maxUserText);
    final restored = root['restoredTurnId'];
    if (restored != null) {
      if (restored is! String || turns.isEmpty) {
        _invalid();
      }
      final last = turns.last;
      if (last.id != restored ||
          last.userVisibility == ChatMessageVisibility.deleted ||
          last.assistantVisibility == ChatMessageVisibility.deleted ||
          draft.trim() != last.userText.trim() ||
          // Regeneration preserves the draft marker even through completion.
          // Older documents could only restore an unfinished reply.
          (version <= 15 &&
              (last.status == ChatTurnStatus.complete ||
                  last.status == ChatTurnStatus.generating))) {
        _invalid();
      }
    }
    final opening =
        stream?.opening?.mes ??
        (version < 17 ? _text(root, 'opening', maxCharacterText) : '');
    final openingVisibility = version >= 10
        ? _enum(ChatMessageVisibility.values, root['openingVisibility'])
        : ChatMessageVisibility.visible;
    if (openingVisibility == ChatMessageVisibility.deleted &&
        opening.isNotEmpty) {
      _invalid();
    }
    final customTitle = root['customTitle'];
    if (customTitle != null &&
        (customTitle is! String || !ChatSession.isValidTitle(customTitle))) {
      _invalid();
    }
    return ChatSessionSnapshot(
      id: fileId,
      customTitle: customTitle as String?,
      samplingOverrides: version >= 15
          ? ChatSamplingMapper.read(root['samplingOverrides'])
          : const ChatSamplingOverrides.empty(),
      characterOverrides: version >= 14
          ? ChatCharacterOverridesMapper.read(root['characterOverrides'])
          : const ChatCharacterOverrides(),
      sessionNote: version >= 13
          ? ChatSessionNoteMapper.read(root['sessionNote'])
          : const ChatSessionNote(),
      storyScript: root.containsKey(ChatStoryScriptMapper.key)
          ? ChatStoryScriptMapper.read(root[ChatStoryScriptMapper.key])
          : const ChatStoryScript.empty(),
      autoSummary: root.containsKey(ChatAutoSummaryMapper.key)
          ? ChatAutoSummaryMapper.read(root[ChatAutoSummaryMapper.key])
          : const ChatAutoSummary(),
      compaction: root.containsKey(ChatCompactionMapper.key)
          ? ChatCompactionMapper.read(root[ChatCompactionMapper.key])
          : const ChatCompaction.empty(),
      character: character,
      group: group,
      opening: opening,
      openingVisibility: openingVisibility,
      createdAt: created,
      updatedAt: updated,
      revision: revision,
      personaId: personaId as String?,
      modelTarget: version >= 3
          ? ChatSessionTargetMapper.read(root['modelTarget'])
          : null,
      appearanceOverrides: version >= 3
          ? ChatAppearanceMapper.read(root['appearance'])
          : null,
      resources: version >= 4
          ? ChatResourceMapper.readSelection(
              root['resources'],
              legacyPhrases: version == 4,
              characterWorldbook: version >= 8,
            )
          : const ChatResourceSelection.empty(),
      worldbookTiming: version >= 9
          ? ChatWorldbookTimingMapper.decode(
              root['worldbookTiming'],
              turns.lastOrNull?.id,
            )
          : null,
      worldbookSettings: version >= 11
          ? ChatWorldbookSettingsMapper.read(root['worldbookSettings'])
          : const ChatWorldbookSettings.defaults(),
      pluginGrants: version >= 5
          ? ChatPluginGrantMapper.decode(root['pluginGrants'])
          : const [],
      pluginGenerationMode: PluginSessionPolicy.fromStoredGenerationMode(
        sessionId: fileId,
        value: version >= 21 ? root['pluginGenerationMode'] : null,
      ).generationMode,
      turns: turns,
      messageStream:
          stream ??
          v16 ??
          ChatMessageStream.fromTurns(
            opening: opening,
            openingVisibility: openingVisibility,
            turns: turns,
            characterName: character.name,
            createdAt: created,
          ),
      draft: draft,
      restoredTurnId: restored as String?,
      failure: _failure(root['failure']),
      routingCursors: version >= 2
          ? ChatRoutingMapper.readCursors(root['routingCursors'])
          : const [],
    );
  }

  static ChatReply _reply(
    Map<String, Object?> entry,
    int version,
    ChatMessageVisibility visibility,
  ) {
    final text = _text(entry, 'assistantText', maxAssistantText);
    final status = _enum(ChatTurnStatus.values, entry['status']);
    final failure = _failure(entry['failure']);
    if ((status == ChatTurnStatus.complete &&
            text.trim().isEmpty &&
            visibility != ChatMessageVisibility.deleted) ||
        ((status == ChatTurnStatus.complete ||
                status == ChatTurnStatus.generating) &&
            failure != null) ||
        ((status == ChatTurnStatus.failed ||
                status == ChatTurnStatus.truncated) &&
            failure == null)) {
      _invalid();
    }
    return ChatReply(
      text: text,
      status: status,
      failure: failure,
      sampling: version >= 15
          ? ChatSamplingMapper.readFrozen(entry['sampling'])
          : null,
      resourcePins: version >= 4
          ? ChatResourceMapper.readPins(entry['resources'])
          : null,
      routing: version >= 2
          ? ChatRoutingMapper.readRouting(entry['routing'])
          : null,
    );
  }

  /// 读取 v16 之前的整回合条目，并拒绝重复回合 ID。
  static ChatTurn _legacyTurn(Object? value, int version, Set<String> ids) {
    final entry = _object(value, {
      if (version >= 16) ...{
        'id',
        'userText',
        'replies',
        'selectedReply',
      } else
        ..._turnKeys,
      if (version >= 2 && version <= 15) 'routing',
      if (version >= 4 && version <= 15) 'resources',
      if (version >= 10) ...{'userVisibility', 'assistantVisibility'},
      if (version == 15) 'sampling',
    });
    final turn = _readTurn(entry, version);
    if (!ids.add(turn.id)) {
      _invalid();
    }
    return turn;
  }

  static ChatTurn _readTurn(
    Map<String, Object?> entry,
    int version, {
    bool assistantOnly = false,
    bool hasAttachments = false,
  }) {
    final id = _text(entry, 'id', 160, nonempty: true);
    if (_turnId.stringMatch(id) != id) {
      _invalid();
    }
    final userVisibility = version >= 10
        ? _enum(ChatMessageVisibility.values, entry['userVisibility'])
        : ChatMessageVisibility.visible;
    final assistantVisibility = version >= 10
        ? _enum(ChatMessageVisibility.values, entry['assistantVisibility'])
        : ChatMessageVisibility.visible;
    final user = _text(
      entry,
      'userText',
      maxUserText,
      nonempty:
          userVisibility != ChatMessageVisibility.deleted && !hasAttachments,
    );
    final reply = _reply(entry, version, assistantVisibility);
    if ((userVisibility == ChatMessageVisibility.deleted && user.isNotEmpty) ||
        (assistantVisibility == ChatMessageVisibility.deleted &&
            reply.text.isNotEmpty) ||
        (reply.status == ChatTurnStatus.generating &&
            ((!assistantOnly && !userVisibility.includedInHistory) ||
                !assistantVisibility.includedInHistory))) {
      _invalid();
    }
    return ChatTurn(
      id: id,
      userText: user,
      userVisibility: userVisibility,
      assistantVisibility: assistantVisibility,
      assistantText: reply.text,
      status: reply.status,
      failure: reply.failure,
      sampling: reply.sampling,
      resourcePins: reply.resourcePins,
      routing: reply.routing,
    );
  }

  /// 角色卡写入文档的形状；会话主角色与群聊成员共用。
  static Map<String, Object?> _characterDocument(CharacterCard value) => {
    'id': value.id,
    'name': value.name,
    'description': value.description,
    'personality': value.personality,
    'scenario': value.scenario,
    'tags': value.tags,
    'openingMessage': value.openingMessage,
    'format': value.format.name,
    'hasLorebook': value.hasLorebook,
    if (value.hasEmbeddedScripts) 'hasEmbeddedScripts': true,
    if (value.runtimeProtocolId != CharacterCardRuntimeProtocol.nyxNative.name)
      'runtimeProtocol': value.runtimeProtocolId,
    'systemPrompt': value.systemPrompt,
    'postHistoryInstructions': value.postHistoryInstructions,
    'messageExample': value.messageExample,
    'alternateGreetings': value.alternateGreetings,
    // 表情映射只保存标签与逻辑素材路径；图片字节留在离线素材侧车。
    if (value.expressionSprites.isNotEmpty)
      'expressionSprites': value.expressionSprites,
    'depthPrompt': switch (value.depthPrompt) {
      null => null,
      final note => <String, Object?>{
        'prompt': note.prompt,
        'depth': note.depth,
        'role': note.role.name,
      },
    },
  };

  /// 群聊成员与轮转模式；成员保存完整卡片快照，角色卡被删也能继续读取。
  static Map<String, Object?> _groupDocument(ChatGroup group) => {
    'turnMode': group.turnMode.storageValue,
    'manualSpeakerId': group.manualSpeakerId,
    'members': [
      for (final member in group.members)
        {
          'character': _characterDocument(member.character),
          'muted': member.muted,
          'trigger': member.trigger,
        },
    ],
  };

  static ChatGroup? _group(Object? value) {
    if (value == null) return null;
    final fields = _object(value, const {
      'turnMode',
      'manualSpeakerId',
      'members',
    });
    final turnMode = fields['turnMode'];
    final mode = ChatGroupTurnMode.values
        .where((item) => item.storageValue == turnMode)
        .firstOrNull;
    final members = _StreamMapper._list(
      fields['members'],
      ChatGroup.maxMembers,
    );
    final manual = fields['manualSpeakerId'];
    if (mode == null ||
        members.isEmpty ||
        (manual != null && manual is! String)) {
      _invalid();
    }
    final parsed = <ChatGroupMember>[];
    for (final raw in members) {
      final entry = _object(raw, const {'character', 'muted', 'trigger'});
      final muted = entry['muted'];
      final trigger = entry['trigger'];
      if (muted is! bool || trigger is! bool) {
        _invalid();
      }
      parsed.add(
        ChatGroupMember(
          character: _character(entry['character'], currentVersion),
          muted: muted,
          trigger: trigger,
        ),
      );
    }
    try {
      return ChatGroup(
        members: parsed,
        turnMode: mode,
        manualSpeakerId: manual as String?,
      );
    } on ArgumentError {
      _invalid();
    }
  }

  static CharacterCard _character(Object? value, int version) {
    final prompts = version >= 6;
    // v17 adds the sparse script hint; v18 adds explicit runtime protocol.
    final hasScriptFlag =
        version >= 17 &&
        value is Map<String, Object?> &&
        value.containsKey('hasEmbeddedScripts');
    final hasRuntimeProtocol =
        version >= 18 &&
        value is Map<String, Object?> &&
        value.containsKey('runtimeProtocol');
    // 表情映射按需写入；旧快照没有该键时保持空映射。
    final hasExpressions =
        value is Map<String, Object?> && value.containsKey('expressionSprites');
    final fields = _object(value, {
      ..._characterKeys,
      if (hasScriptFlag) 'hasEmbeddedScripts',
      if (hasRuntimeProtocol) 'runtimeProtocol',
      if (hasExpressions) 'expressionSprites',
      if (prompts) ..._promptCharacterKeys,
    });
    final tags = fields['tags'];
    if (tags is! List) {
      _invalid();
    }
    for (final tag in tags) {
      if (tag is! String) {
        _invalid();
      }
    }
    if (fields['hasLorebook'] is! bool) {
      _invalid();
    }
    if (hasScriptFlag && fields['hasEmbeddedScripts'] is! bool) {
      _invalid();
    }
    final greetings = prompts ? fields['alternateGreetings'] : const <String>[];
    if (greetings is! List) {
      _invalid();
    }
    for (final greeting in greetings) {
      if (greeting is! String ||
          (greeting.isNotEmpty && greeting.trim().isEmpty)) {
        _invalid();
      }
    }
    String prompt(String key) =>
        prompts ? _text(fields, key, maxCharacterText) : '';
    final protocol = hasRuntimeProtocol
        ? _text(fields, 'runtimeProtocol', 128, nonempty: true)
        : CharacterCardRuntimeProtocol.nyxNative.name;
    if (!CharacterCard.isValidRuntimeProtocol(protocol)) _invalid();
    final builtInProtocol = CharacterCardRuntimeProtocol.values
        .where((value) => value.name == protocol)
        .firstOrNull;
    return CharacterCard(
      id: _text(fields, 'id', null, nonempty: true),
      name: _text(fields, 'name', maxCharacterText, nonempty: true),
      description: _text(fields, 'description', maxCharacterText),
      personality: _text(fields, 'personality', maxCharacterText),
      scenario: _text(fields, 'scenario', maxCharacterText),
      openingMessage: _text(fields, 'openingMessage', maxCharacterText),
      tags: List<String>.unmodifiable(tags.cast<String>()),
      format: _enum(CharacterCardFormat.values, fields['format']),
      source: TestCharacterSource.builtIn,
      hasLorebook: fields['hasLorebook'] as bool,
      hasEmbeddedScripts: hasScriptFlag
          ? fields['hasEmbeddedScripts'] as bool
          : false,
      runtimeProtocol: builtInProtocol ?? CharacterCardRuntimeProtocol.nyxNative,
      declaredRuntimeProtocol: builtInProtocol == null ? protocol : null,
      systemPrompt: prompt('systemPrompt'),
      postHistoryInstructions: prompt('postHistoryInstructions'),
      messageExample: prompt('messageExample'),
      alternateGreetings: List<String>.unmodifiable(greetings.cast<String>()),
      depthPrompt: prompts ? _depthPrompt(fields['depthPrompt']) : null,
      expressionSprites: hasExpressions
          ? _expressionSprites(fields['expressionSprites'])
          : const {},
    );
  }

  static CharacterExpressionSprites _expressionSprites(Object? value) {
    if (value is! Map<String, Object?>) _invalid();
    final result = <String, String>{};
    for (final entry in value.entries) {
      final path = entry.value;
      if (normalizeCharacterExpression(entry.key) != entry.key ||
          path is! String ||
          !isCharacterOfflineAssetPath(path)) {
        _invalid();
      }
      result[entry.key] = path;
    }
    return Map.unmodifiable(result);
  }

  static CharacterDepthPrompt? _depthPrompt(Object? value) {
    if (value == null) {
      return null;
    }
    final fields = _object(value, const {'prompt', 'depth', 'role'});
    final depth = fields['depth'];
    if (depth is! int || depth < 0) {
      _invalid();
    }
    return CharacterDepthPrompt(
      prompt: _text(fields, 'prompt', maxCharacterText, nonempty: true),
      depth: depth,
      role: _enum(PromptRole.values, fields['role']),
    );
  }

  static Map<String, Object?> _object(Object? value, Set<String> keys) {
    if (value is! Map<String, Object?> ||
        value.length != keys.length ||
        !keys.every(value.containsKey)) {
      _invalid();
    }
    return value;
  }

  static String _text(
    Map<String, Object?> map,
    String key,
    int? limit, {
    bool nonempty = false,
  }) {
    final value = map[key];
    if (value is! String || (nonempty && value.trim().isEmpty)) {
      _invalid();
    }
    if (limit != null && value.length > limit) {
      _tooLarge();
    }
    return value;
  }

  static DateTime _date(Map<String, Object?> map, String key) {
    final text = _text(map, key, 64);
    final value = DateTime.tryParse(text);
    // Canonical UTC only: reject invalid dates normalized by DateTime.parse.
    if (value == null || !value.isUtc || value.toIso8601String() != text) {
      _invalid();
    }
    return value;
  }

  static T _enum<T extends Enum>(List<T> values, Object? name) {
    for (final value in values) {
      if (value.name == name) {
        return value;
      }
    }
    _invalid();
  }

  static ChatFailureKind? _failure(Object? value) =>
      value == null ? null : _enum(ChatFailureKind.values, value);

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);

  static Never _tooLarge() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
}
