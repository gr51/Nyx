// 将卡片会话端口逐项委托给现有聊天视图模型，不建立第二套状态或写入路径。
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart'
    show NyxVariableScope;
import 'package:nyx/features/stories/data/services/chat_card_generation_host.dart';
import 'package:nyx/features/stories/domain/models/chat_character_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_sampling_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_worldbook_settings.dart';
import 'package:nyx/features/stories/domain/models/variable_snapshot.dart';

import '../view_models/chat_session_settings_token.dart';
import '../view_models/chat_view_model.dart';
import 'chat_card_session_host.dart';

final class ChatCardSessionAdapter implements ChatCardSessionHost {
  const ChatCardSessionAdapter(this._chat);

  final ChatViewModel _chat;

  @override
  ChatSession? get currentSession => _chat.currentSession;
  @override
  String? get sessionId => _chat.sessionId;
  @override
  List<ChatSession> get sessions => _chat.sessions;
  @override
  ResourceCatalogRepository? get resources => _chat.resources;
  @override
  PersonaRepository? get personaRepository => _chat.personaRepository;
  @override
  PersonaLibrary get personaLibrary => _chat.personaLibrary;
  @override
  bool get personasUnavailable => _chat.personasUnavailable;
  @override
  bool get loading => _chat.loading;
  @override
  bool get loadFailed => _chat.loadFailed;
  @override
  bool get busy => _chat.busy;
  @override
  bool get canEditMessages => _chat.canEditMessages;
  @override
  bool get canSend => _chat.canSend;
  @override
  bool get canContinueLast => _chat.canContinueLast;
  @override
  String get draft => _chat.draft;
  @override
  int get completedReplySerial => _chat.completedReplySerial;
  @override
  String? get completedReplyTurnId => _chat.completedReplyTurnId;
  @override
  ChatMessageStream? deferredPresentationStream(String? sessionId) =>
      _chat.deferredPresentationStream(sessionId);
  @override
  bool isSandboxProjectionHeld(String? sessionId) =>
      _chat.isSandboxProjectionHeld(sessionId);

  @override
  void addListener(void Function() listener) => _chat.addListener(listener);
  @override
  void removeListener(void Function() listener) =>
      _chat.removeListener(listener);
  @override
  void addDraftListener(void Function() listener) =>
      _chat.draftChanges.addListener(listener);
  @override
  void removeDraftListener(void Function() listener) =>
      _chat.draftChanges.removeListener(listener);
  @override
  ChatSessionSettingsToken? captureSettings() => _chat.captureSettings();
  @override
  bool isSettingsCurrent(ChatSessionSettingsToken token) =>
      _chat.isSettingsCurrent(token);
  @override
  bool canManageSession(String id) => _chat.canManageSession(id);
  @override
  void openSession(String id) => _chat.openSession(id);
  @override
  void setDraft(String value) => _chat.setDraft(value);
  @override
  bool send(String text) => _chat.send(text);
  @override
  bool continueLast() => _chat.continueLast();
  @override
  bool regenerateLast() => _chat.regenerateLast();
  @override
  void stop() => _chat.stop();
  @override
  Future<bool> flush() => _chat.flush();
  @override
  bool sendCardMessageAndGenerate(
    String text, {
    required bool Function() isAuthorized,
  }) => _chat.sendCardMessageAndGenerate(text, isAuthorized: isAuthorized);
  @override
  bool triggerCardReply(int expectedRevision) =>
      _chat.triggerCardReply(expectedRevision);
  @override
  VariableSnapshot? readActiveVariableSnapshot(String chatId) =>
      _chat.readActiveVariableSnapshot(chatId);
  @override
  Future<Map<String, Object?>> readVariableScope(NyxVariableScope scope) =>
      _chat.readVariableScope(scope);
  @override
  Future<int?> replaceSharedPluginVariableScope(
    String sessionId,
    NyxVariableScope scope,
    Map<String, Object?> values, {
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) => _chat.replaceSharedPluginVariableScope(
    sessionId,
    scope,
    values,
    isCurrent: isCurrent,
    revoked: revoked,
  );
  @override
  Future<bool> saveDetachedSession(
    ChatSessionSnapshot snapshot, {
    required bool Function() isCurrent,
  }) => _chat.saveDetachedSession(snapshot, isCurrent: isCurrent);
  @override
  Future<bool> updateSessionCharacterSnapshot(
    Future<CharacterCard> Function(bool Function() isCurrent) saveCharacter, {
    required bool Function() isCurrent,
  }) =>
      _chat.updateSessionCharacterSnapshot(saveCharacter, isCurrent: isCurrent);
  @override
  Future<int> commitCardScriptStream(
    ChatMessageStream stream, {
    List<ChatMessageRecord> updates = const [],
    Map<String, Object?> scopedVariables = const {},
    Map<String, Object?> metadataPatch = const {},
    required int expectedRevision,
    required bool Function() isCurrent,
  }) => _chat.commitCardScriptStream(
    stream,
    updates: updates,
    scopedVariables: scopedVariables,
    metadataPatch: metadataPatch,
    expectedRevision: expectedRevision,
    isCurrent: isCurrent,
  );
  @override
  Future<int> commitCardScriptStructure(
    ChatMessageStream stream, {
    required String sessionId,
    required int expectedRevision,
    required int sourceIndex,
    required String sourceId,
    required int sourceSwipeId,
    required bool Function() isCurrent,
    Map<String, Object?>? chatVariables,
  }) => _chat.commitCardScriptStructure(
    stream,
    sessionId: sessionId,
    expectedRevision: expectedRevision,
    sourceIndex: sourceIndex,
    sourceId: sourceId,
    sourceSwipeId: sourceSwipeId,
    isCurrent: isCurrent,
    chatVariables: chatVariables,
  );
  @override
  Future<int> commitCardCharacterOverrides(
    ChatSessionSettingsToken token,
    ChatCharacterOverrides value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) => _chat.commitCardCharacterOverrides(
    token,
    value,
    expectedRevision: expectedRevision,
    isCurrent: isCurrent,
  );
  @override
  Future<int> commitCardSamplingOverrides(
    ChatSessionSettingsToken token,
    ChatSamplingOverrides value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) => _chat.commitCardSamplingOverrides(
    token,
    value,
    expectedRevision: expectedRevision,
    isCurrent: isCurrent,
  );
  @override
  Future<int> commitCardResourceSelection(
    ChatSessionSettingsToken token,
    ChatResourceSelection value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) => _chat.commitCardResourceSelection(
    token,
    value,
    expectedRevision: expectedRevision,
    isCurrent: isCurrent,
  );

  @override
  Future<PersonaLibrary> savePersonaLibrary(
    PersonaLibrary library, {
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) throw StateError('stale');
    final saved = await _chat.savePersonaLibrary(library, isCurrent: isCurrent);
    if (!isCurrent()) throw StateError('stale');
    await _chat.refreshPersonas();
    if (!isCurrent()) throw StateError('stale');
    return saved;
  }

  @override
  Future<bool> setSessionPersona(
    ChatSessionSettingsToken token,
    String? personaId, {
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent() || !_chat.isSettingsCurrent(token)) return false;
    final changed = _chat.setPersona(token, personaId);
    if (!changed || !isCurrent()) return false;
    await _chat.flush();
    return isCurrent() && _chat.isSettingsCurrent(token);
  }

  @override
  Future<void> refreshPersonas() => _chat.refreshPersonas();

  @override
  Future<int> commitCardWorldbookSettings(
    ChatSessionSettingsToken token,
    ChatWorldbookSettings value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) => _chat.commitCardWorldbookSettings(
    token,
    value,
    expectedRevision: expectedRevision,
    isCurrent: isCurrent,
  );

  @override
  ChatCardGenerationHost createCardGenerationHost({
    required ChatCardGenerationConfirm confirm,
    required bool Function() isAuthorized,
  }) => ChatCardGenerationHost(
    chat: _chat,
    confirm: confirm,
    isAuthorized: isAuthorized,
  );
}
