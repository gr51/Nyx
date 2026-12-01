// 严格映射有版本和大小上限的会话文档，隔离序列化与中断恢复。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_depth_prompt.dart';

import '../../domain/models/chat_failure.dart';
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
import '../../domain/models/chat_auto_summary.dart';
import 'chat_routing_mapper.dart';
import 'chat_plugin_grant_mapper.dart';
import 'chat_session_note_mapper.dart';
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
  // v20: 消息候选稳定身份；v21: 会话级插件生成策略。
  static const currentVersion = 21;
  static const maxFileBytes = 8 * 1024 * 1024;
  static const maxTurns = 1024;
  static const maxRevision = 0x1fffffffffffff;
  static const maxCharacterText = ChatMessageLimits.opening;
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
  static const maxGreetings = 128;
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
      final document = _document(value);
      _bytes(document); // Enforce the total UTF-8 limit as well as field limits.
      return document;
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
      'worldbookSettings': ChatWorldbookSettingsMapper.encode(value.worldbookSettings),
      'worldbookTiming': ChatWorldbookTimingMapper.encode(value.worldbookTiming),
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
      'characterOverrides': ChatCharacterOverridesMapper.encode(value.characterOverrides),
      'samplingOverrides': ChatSamplingMapper.write(value.samplingOverrides),
      // 默认关闭时省略字段，旧文档按关闭读取。
      ChatAutoSummaryMapper.key: ?ChatAutoSummaryMapper.encode(value.autoSummary),
      'createdAt': value.createdAt.toUtc().toIso8601String(),
      'updatedAt': value.updatedAt.toUtc().toIso8601String(),
      'character': <String, Object?>{
        'id': value.character.id,
        'name': value.character.name,
        'description': value.character.description,
        'personality': value.character.personality,
        'scenario': value.character.scenario,
        'tags': value.character.tags,
        'openingMessage': value.character.openingMessage,
        'format': value.character.format.name,
        'hasLorebook': value.character.hasLorebook,
        if (value.character.hasEmbeddedScripts) 'hasEmbeddedScripts': true,
        if (value.character.runtimeProtocol !=
            CharacterCardRuntimeProtocol.nyxNative)
          'runtimeProtocol': value.character.runtimeProtocol.name,
        'systemPrompt': value.character.systemPrompt,
        'postHistoryInstructions': value.character.postHistoryInstructions,
        'messageExample': value.character.messageExample,
        'alternateGreetings': value.character.alternateGreetings,
        'depthPrompt': switch (value.character.depthPrompt) {
          null => null,
          final note => <String, Object?>{
            'prompt': note.prompt,
            'depth': note.depth,
            'role': note.role.name,
          },
        },
      },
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

  static Uint8List _bytes(Map<String, Object?> document) {
    final output = _BoundedSessionBytes();
    final encoder = JsonUtf8Encoder().startChunkedConversion(output);
    encoder.add(document);
    encoder.close();
    return output.bytes.takeBytes();
  }

  /// Disabling recovery is only for comparing a committed revision on save.
  static ChatSessionSnapshot decode(
    List<int> bytes, {
    required String fileId,
    bool recoverInterrupted = true,
  }) {
    if (bytes.length > maxFileBytes) {
      _tooLarge();
    }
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
      if (version >= 17) ...{'messages', 'turnLinks', 'openingMessageId', 'chatMetadata', 'characterVariables'},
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
    final legacyTurns = [for (final value in entries) _legacyTurn(value, version, ids)];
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
          (version <= 15 && (last.status == ChatTurnStatus.complete ||
              last.status == ChatTurnStatus.generating))) {
        _invalid();
      }
    }
    final opening = stream?.opening?.mes ?? (version < 17
        ? _text(root, 'opening', maxCharacterText) : '');
    if (opening.length > maxCharacterText) {
      _tooLarge();
    }
    final openingVisibility = version >= 10
        ? _enum(ChatMessageVisibility.values, root['openingVisibility'])
        : ChatMessageVisibility.visible;
    if (openingVisibility == ChatMessageVisibility.deleted && opening.isNotEmpty) {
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
      samplingOverrides: version >= 15 ? ChatSamplingMapper.read(root['samplingOverrides'])
          : const ChatSamplingOverrides.empty(),
      characterOverrides: version >= 14
          ? ChatCharacterOverridesMapper.read(root['characterOverrides'])
          : const ChatCharacterOverrides(),
      sessionNote: version >= 13
          ? ChatSessionNoteMapper.read(root['sessionNote'])
          : const ChatSessionNote(),
      autoSummary: root.containsKey(ChatAutoSummaryMapper.key)
          ? ChatAutoSummaryMapper.read(root[ChatAutoSummaryMapper.key])
          : const ChatAutoSummary(),
      character: character,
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
              root['worldbookTiming'], turns.lastOrNull?.id,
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
      messageStream: stream ?? v16 ?? ChatMessageStream.fromTurns(
        opening: opening, openingVisibility: openingVisibility, turns: turns,
        characterName: character.name, createdAt: created,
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
    if ((status == ChatTurnStatus.complete && text.trim().isEmpty &&
            visibility != ChatMessageVisibility.deleted) ||
        ((status == ChatTurnStatus.complete || status == ChatTurnStatus.generating) &&
            failure != null) ||
        ((status == ChatTurnStatus.failed || status == ChatTurnStatus.truncated) &&
            failure == null)) {
      _invalid();
    }
    return ChatReply(
      text: text,
      status: status,
      failure: failure,
      sampling: version >= 15 ? ChatSamplingMapper.readFrozen(entry['sampling']) : null,
      resourcePins: version >= 4 ? ChatResourceMapper.readPins(entry['resources']) : null,
      routing: version >= 2 ? ChatRoutingMapper.readRouting(entry['routing']) : null,
    );
  }

  /// 读取 v16 之前的整回合条目，并拒绝重复回合 ID。
  static ChatTurn _legacyTurn(Object? value, int version, Set<String> ids) {
    final entry = _object(value, {
      if (version >= 16)
        ...{'id', 'userText', 'replies', 'selectedReply'}
      else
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
      nonempty: userVisibility != ChatMessageVisibility.deleted,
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

  static CharacterCard _character(Object? value, int version) {
    final prompts = version >= 6;
    // v17 adds the sparse script hint; v18 adds explicit runtime protocol.
    final hasScriptFlag = version >= 17 &&
        value is Map<String, Object?> &&
        value.containsKey('hasEmbeddedScripts');
    final hasRuntimeProtocol = version >= 18 &&
        value is Map<String, Object?> &&
        value.containsKey('runtimeProtocol');
    final fields = _object(value, {
      ..._characterKeys,
      if (hasScriptFlag) 'hasEmbeddedScripts',
      if (hasRuntimeProtocol) 'runtimeProtocol',
      if (prompts) ..._promptCharacterKeys,
    });
    final tags = fields['tags'];
    if (tags is! List) {
      _invalid();
    }
    if (tags.length > 64) {
      _tooLarge();
    }
    for (final tag in tags) {
      if (tag is! String) {
        _invalid();
      }
      if (tag.length > 120) {
        _tooLarge();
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
    if (greetings.length > maxGreetings) {
      _tooLarge();
    }
    for (final greeting in greetings) {
      if (greeting is! String ||
          (greeting.isNotEmpty && greeting.trim().isEmpty)) {
        _invalid();
      }
      if (greeting.length > maxCharacterText) {
        _tooLarge();
      }
    }
    String prompt(String key) =>
        prompts ? _text(fields, key, maxCharacterText) : '';
    return CharacterCard(
      id: _text(fields, 'id', 256, nonempty: true),
      name: _text(fields, 'name', 160, nonempty: true),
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
      runtimeProtocol: hasRuntimeProtocol
          ? _enum(
              CharacterCardRuntimeProtocol.values,
              fields['runtimeProtocol'],
            )
          : CharacterCardRuntimeProtocol.nyxNative,
      systemPrompt: prompt('systemPrompt'),
      postHistoryInstructions: prompt('postHistoryInstructions'),
      messageExample: prompt('messageExample'),
      alternateGreetings: List<String>.unmodifiable(greetings.cast<String>()),
      depthPrompt: prompts ? _depthPrompt(fields['depthPrompt']) : null,
    );
  }

  static CharacterDepthPrompt? _depthPrompt(Object? value) {
    if (value == null) {
      return null;
    }
    final fields = _object(value, const {'prompt', 'depth', 'role'});
    final depth = fields['depth'];
    if (depth is! int || depth < 0 || depth > CharacterDepthPrompt.maxDepth) {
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
    int limit, {
    bool nonempty = false,
  }) {
    final value = map[key];
    if (value is! String || (nonempty && value.trim().isEmpty)) {
      _invalid();
    }
    if (value.length > limit) {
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

/// Stops encoding at the byte cap instead of materializing a huge JSON string.
final class _BoundedSessionBytes implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > ChatSessionMapper.maxFileBytes) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}
