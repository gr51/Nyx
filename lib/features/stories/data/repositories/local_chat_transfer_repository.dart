// 经文档选择器和插件注册表导入聊天，并管理冻结快照的文件保存。
import 'dart:isolate';

import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/smart_import/data/services/import_coordinator.dart';

import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_session_failure.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../../domain/repositories/chat_transfer_repository.dart';
import '../services/chat_export_document.dart';
import '../services/chat_import_draft_codec.dart';

final class LocalChatTransferRepository
    implements ChatImportSelectionRepository {
  const LocalChatTransferRepository({
    this.pickFile = pickLocalFile,
    this.saveDocument = saveLocalDocument,
    this.now = DateTime.now,
  });
  final PickLocalFile pickFile;
  final SaveLocalDocument saveDocument;
  final DateTime Function() now;
  @override
  Future<ChatSessionSnapshot?> pick(CharacterCard character) async {
    final selection = await pickImport(character);
    if (selection == null) return null;
    if (!selection.isCurrent()) {
      throw const ChatTransferFailure(ChatTransferIssue.stale);
    }
    return selection.snapshot;
  }

  @override
  Future<ChatImportSelection?> pickImport(CharacterCard character) async {
    try {
      final file = await pickFile(
        extensions: const ['json', 'jsonl'],
        maxBytes: ChatImportDraftCodec.maxFileBytes,
      );
      if (file == null) return null;
      return await const ImportCoordinator().dispatch<ChatImportSelection>(
        fileName: file.name,
        bytes: file.bytes,
        parseNative: () async {
          if (detectNyxNativeMarker(file.bytes) !=
              NyxNativeImportMarker.chatExport) {
            throw const ChatTransferFailure(ChatTransferIssue.unsupported);
          }
          final draft = await ChatImportDraftCodec.decodeNative(file.bytes);
          final snapshot = await draft.materialize(character, now());
          return (snapshot: snapshot, isCurrent: () => true);
        },
        accepts: (result) => result.chat != null,
        acceptsRejection: (_, _, kind) => kind == null || kind == 'chat',
        onPluginHandled: (resolved) async {
          final payload = resolved.result.chat!;
          final draft = await ChatImportDraftCodec.decode(
            payload.bytes,
            pluginId: payload.pluginId,
          );
          final snapshot = await draft.materialize(character, now());
          if (!resolved.isCurrent()) {
            throw const ChatTransferFailure(ChatTransferIssue.stale);
          }
          return (snapshot: snapshot, isCurrent: resolved.isCurrent);
        },
        onPluginRejected: (_) =>
            throw const ChatTransferFailure(ChatTransferIssue.malformed),
        onUnhandledFallback: (_) =>
            throw const ChatTransferFailure(ChatTransferIssue.unsupported),
      );
    } on ChatTransferFailure {
      rethrow;
    } on LocalDocumentTooLarge {
      throw const ChatTransferFailure(ChatTransferIssue.tooLarge);
    } on ChatSessionFailure catch (error) {
      throw ChatTransferFailure(
        error.kind == ChatSessionFailureKind.tooLarge
            ? ChatTransferIssue.tooLarge
            : ChatTransferIssue.malformed,
      );
    } on FormatException {
      throw const ChatTransferFailure(ChatTransferIssue.malformed);
    } catch (_) {
      throw const ChatTransferFailure(ChatTransferIssue.unreadable);
    }
  }

  @override
  Future<ChatTransferResult> export(
    ChatSessionSnapshot snapshot, {
    required String userName,
    required bool Function() canSave,
  }) async {
    if (!canSave()) return ChatTransferResult.stale;
    final bytes = await Isolate.run(
      () => ChatExportDocument.encodeNative((
        snapshot: snapshot,
        userName: userName,
      )),
    );
    if (!canSave()) return ChatTransferResult.stale;
    try {
      final result = await saveDocument(
        suggestedName: 'chat-${snapshot.id}.nyx-chat.json',
        mimeType: 'application/json',
        bytes: bytes,
      );
      return result == LocalDocumentSaveResult.saved
          ? ChatTransferResult.saved
          : ChatTransferResult.cancelled;
    } on LocalDocumentSaveException catch (error) {
      throw ChatTransferFailure(switch (error.issue) {
        LocalDocumentSaveIssue.unavailable => ChatTransferIssue.unavailable,
        LocalDocumentSaveIssue.busy => ChatTransferIssue.busy,
        LocalDocumentSaveIssue.failed => ChatTransferIssue.save,
      });
    } catch (_) {
      throw const ChatTransferFailure(ChatTransferIssue.save);
    }
  }
}
