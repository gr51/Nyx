// 声明卡片运行时所需的纯会话端口；状态、授权与持久化仍由聊天 owner 负责。
import 'package:nyx/features/stories/domain/models/chat_worldbook_settings.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_character_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_sampling_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart'
    show NyxVariableScope;
import 'package:nyx/features/stories/data/services/chat_card_generation_host.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/variable_snapshot.dart';

import '../view_models/chat_session_settings_token.dart';

/// 组合适配器只转发到现有会话 owner，不缓存会话、修订、草稿或授权。
abstract interface class ChatCardSessionHost {
  ChatSession? get currentSession;
  String? get sessionId;
  List<ChatSession> get sessions;
  ResourceCatalogRepository? get resources;
  bool get loading;
  bool get loadFailed;
  bool get busy;
  bool get canEditMessages;
  bool get canSend;
  bool get canContinueLast;
  String get draft;
  int get completedReplySerial;
  String? get completedReplyTurnId;
  ChatMessageStream? deferredPresentationStream(String? sessionId);
  bool isSandboxProjectionHeld(String? sessionId);

  void addListener(void Function() listener);
  void removeListener(void Function() listener);
  void addDraftListener(void Function() listener);
  void removeDraftListener(void Function() listener);
  ChatSessionSettingsToken? captureSettings();
  bool isSettingsCurrent(ChatSessionSettingsToken token);
  bool canManageSession(String id);
  void openSession(String id);
  void setDraft(String value);
  bool send(String text);
  bool continueLast();
  bool regenerateLast();
  void stop();
  Future<bool> flush();
  bool sendCardMessageAndGenerate(
    String text, {
    required bool Function() isAuthorized,
  });
  bool triggerCardReply(int expectedRevision);
  VariableSnapshot? readActiveVariableSnapshot(String chatId);
  Future<Map<String, Object?>> readVariableScope(NyxVariableScope scope);
  Future<int?> replaceSharedPluginVariableScope(
    String sessionId,
    NyxVariableScope scope,
    Map<String, Object?> values, {
    required bool Function() isCurrent,
    required Future<void> revoked,
  });
  Future<bool> saveDetachedSession(
    ChatSessionSnapshot snapshot, {
    required bool Function() isCurrent,
  });
  Future<bool> updateSessionCharacterSnapshot(
    Future<CharacterCard> Function(bool Function() isCurrent) saveCharacter, {
    required bool Function() isCurrent,
  });
  Future<int> commitCardScriptStream(
    ChatMessageStream stream, {
    List<ChatMessageRecord> updates = const [],
    Map<String, Object?> scopedVariables = const {},
    Map<String, Object?> metadataPatch = const {},
    required int expectedRevision,
    required bool Function() isCurrent,
  });
  Future<int> commitCardScriptStructure(
    ChatMessageStream stream, {
    required String sessionId,
    required int expectedRevision,
    required int sourceIndex,
    required String sourceId,
    required int sourceSwipeId,
    required bool Function() isCurrent,
    Map<String, Object?>? chatVariables,
  });
  Future<int> commitCardCharacterOverrides(
    ChatSessionSettingsToken token,
    ChatCharacterOverrides value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  });
  Future<int> commitCardSamplingOverrides(
    ChatSessionSettingsToken token,
    ChatSamplingOverrides value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  });
  Future<int> commitCardResourceSelection(
    ChatSessionSettingsToken token,
    ChatResourceSelection value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  });

  PersonaRepository? get personaRepository;
  PersonaLibrary get personaLibrary;
  bool get personasUnavailable;
  Future<PersonaLibrary> savePersonaLibrary(
    PersonaLibrary library, {
    required bool Function() isCurrent,
  });
  Future<bool> setSessionPersona(
    ChatSessionSettingsToken token,
    String? personaId, {
    required bool Function() isCurrent,
  });
  Future<void> refreshPersonas();

  Future<int> commitCardWorldbookSettings(
    ChatSessionSettingsToken token,
    ChatWorldbookSettings value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  });

  /// 在组合层接线原有生成 owner；运行时不取得完整聊天视图模型。
  ChatCardGenerationHost createCardGenerationHost({
    required ChatCardGenerationConfirm confirm,
    required bool Function() isAuthorized,
  });
}
